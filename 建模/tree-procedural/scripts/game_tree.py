"""小型游戏树木生成??????异世界风 · 饥荒描边???· ???bpy 管线???
???world_tree.py 派生：同一套技术栈（空间殖???+ 管道模型 + Bezier 曲线 +
Inverted Hull 反壳描边 + 批处理合并），尺度缩到游戏单位（2~6m 小树）???
两条产出线：
    异世界变体（--variant）：发光灵树 / 紫晶???/ 花树 / 焰秋 ???5 种，5 种草簇配???    现实树种???-species）：???/ ???/ ???/ 白桦 / ???/ 棕榈 6 种，各带专属树形与叶片技???
运行
====
    blender --background --factory-startup --python game_tree.py -- --all [--seed 1] [--outdir DIR]
    blender --background --factory-startup --python game_tree.py -- --variant glowmoon 7 --render out.png --export out.glb
    blender --background --factory-startup --python game_tree.py -- --species pine 3 --render out.png --export out.glb
"""

import copy
import math
import colorsys
import os
import random
import sys
import time

import bpy
import bmesh
from mathutils import Vector, noise

# ================================================================ 基础参数

BASE_PARAMS = dict(
    trunk_h=4.2,             # 主干高度（米???
    trunk_bevel=0.16,        # 主干管半???
    trunk_bevel_res=3,       # 管边数（游戏资产取低模）
    amp=(0.16, 0.07, 0.03),  # 三频正弦扭曲振幅
    n_roots=6,               # 根部撑脚数量
    root_bevel=0.10,         # 根部管半???    # 空间殖民算法（尺度已缩放到小树）
    sc=dict(
        n_attractors=170,
        n_initial=5,
        initial_up=0.50,
        influence_dist=1.5,
        kill_dist=0.40,
        step=0.26,
        max_iter=60,
        up_bias=0.22,
        gravity=0.035,
        leaf_radius=0.022,   # 末端枝半???
        root_radius=0.075,   # 初始枝半径（与主干衔接）
        radius_fat=1.05,
    ),
    branch_start=0.55,       # 分枝起点（主干高度比例，避免光秃长干???
    leaf_r=(0.16, 0.32),     # 叶团半径范围（加??????树冠更饱满）
    leaf_sub=0.05,           # 叶团散布系数（相???canopy???    # 树冠椭球（相???trunk_h 的比例）
    canopy_dx=0.50,
    canopy_dy=0.50,
    canopy_dz=0.52,
    canopy_lift=0.14,        # 树冠中心相对主干顶的抬升比例
    # 顶点色色彩噪声（COLOR_0，随 .glb 导出；补偿材质噪声不导出的限制）
    color_noise_amp=0.14,     # 顶点亮度扰动幅度（±）
    color_noise_scale=5.0,    # 噪声频率（世界尺度）
    # 描边（饥荒风 Inverted Hull???
    outline_bark=0.013,
    outline_leaf=0.013,
    outline_moss=0.006,
    scale=1.0,                # 高度档位???.0 亚乔???/ 1.6 乔木 / 2.4 优势???
)

# ================================================================ 异世界变???
VARIANTS = dict(
    verdant=dict(
        label="苍翠阔叶",
        bark=(0.24, 0.17, 0.11), root=(0.20, 0.14, 0.09),
        leaf=(0.26, 0.48, 0.18), leaf2=(0.52, 0.62, 0.26),
        accent=(0.80, 0.46, 0.14), accent_p=0.10,
        leaf_glow=0.0, accent_glow=0.0,
        shape=dict(trunk_h=3.8, canopy_dz=0.54, canopy_lift=0.14),
    ),
    ember=dict(
        label="焰秋",
        bark=(0.20, 0.14, 0.10), root=(0.16, 0.11, 0.08),
        leaf=(0.70, 0.28, 0.10), leaf2=(0.84, 0.48, 0.12),
        accent=(0.88, 0.18, 0.10), accent_p=0.16,
        leaf_glow=0.0, accent_glow=0.0,
        shape=dict(trunk_h=3.6, canopy_dx=0.44, canopy_dz=0.48, canopy_lift=0.12,
                   gravity=0.05),
    ),
    glowmoon=dict(
        label="蓝月灵树",
        bark=(0.14, 0.18, 0.26), root=(0.11, 0.14, 0.21),
        leaf=(0.08, 0.42, 0.48), leaf2=(0.16, 0.60, 0.60),
        accent=(0.36, 0.96, 0.96), accent_p=0.12,
        leaf_glow=0.35, accent_glow=1.8,
        fruits=dict(color=(0.30, 0.85, 1.00), n=22),
        shape=dict(gravity=0.07, canopy_dz=0.56, canopy_lift=0.16,
                   trunk_h=4.0, canopy_dx=0.46, canopy_dy=0.46),
    ),
    amethyst=dict(
        label="紫晶???",
        bark=(0.19, 0.16, 0.23), root=(0.15, 0.13, 0.19),
        leaf=(0.24, 0.48, 0.20), leaf2=(0.44, 0.60, 0.26),
        accent=(0.54, 0.26, 0.80), accent_p=0.06,
        leaf_glow=0.0, accent_glow=0.0,
        crystals=dict(color=(0.45, 0.22, 0.85), n=14),
        shape=dict(trunk_h=4.6, canopy_dx=0.40, canopy_dy=0.40,
                   canopy_dz=0.58, canopy_lift=0.18),
    ),
    blossom=dict(
        label="绯樱",
        bark=(0.26, 0.19, 0.17), root=(0.21, 0.15, 0.13),
        leaf=(0.88, 0.40, 0.52), leaf2=(0.96, 0.56, 0.64),
        accent=(0.99, 0.78, 0.85), accent_p=0.22,
        leaf_glow=0.0, accent_glow=0.0,
        shape=dict(trunk_h=3.6, canopy_dx=0.50, canopy_dy=0.50,
                   canopy_dz=0.52, canopy_lift=0.14),
    ),
)

# 现实树种专属调色板（仅由 SPECIES 引用：松/白桦/棕榈三套；柳/???樱复用上面的
# verdant / ember / blossom）。并???VARIANTS 以便复用 build_materials???
VARIANTS.update(
    pine=dict(
        label="松树",
        bark=(0.23, 0.16, 0.10), root=(0.19, 0.13, 0.08),
        leaf=(0.08, 0.34, 0.14), leaf2=(0.16, 0.46, 0.16),
        accent=(0.58, 0.40, 0.14), accent_p=0.06,
        leaf_glow=0.0, accent_glow=0.0,
        shape=dict(trunk_h=4.2),
    ),
    birch=dict(
        label="白桦",
        bark=(0.86, 0.83, 0.75), root=(0.72, 0.68, 0.58),
        leaf=(0.34, 0.60, 0.16), leaf2=(0.48, 0.72, 0.20),
        accent=(0.95, 0.93, 0.86), accent_p=0.10,
        leaf_glow=0.0, accent_glow=0.0,
        shape=dict(trunk_h=3.6),
    ),
    palm=dict(
        label="棕榈",
        bark=(0.32, 0.24, 0.14), root=(0.27, 0.20, 0.11),
        leaf=(0.18, 0.56, 0.12), leaf2=(0.32, 0.66, 0.16),
        accent=(0.68, 0.50, 0.16), accent_p=0.08,
        leaf_glow=0.0, accent_glow=0.0,
        shape=dict(trunk_h=4.2),
    ),
)

# --all 遍历用的基础变体??? 种，与草簇一一配套）；树种单独???SPECIES 驱动???
BASE_VARIANTS = ["verdant", "ember", "glowmoon", "amethyst", "blossom"]

PARAMS = BASE_PARAMS  # build_tree 时按变体覆盖

# ================================================================ 材质系统

# ================================================================ 色彩对比度增???
# 全局色彩对比度增益：饱和度提???+ 明度对比拉伸（黑描边/高光自动收敛）???# 参数???grass 管线保持一致，保证全资产风格统一???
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
    """提高色彩对比度：sRGB 感知域饱和度增益 + 明度对比拉伸???"""
    r, g, b = _srgb(color[0]), _srgb(color[1]), _srgb(color[2])
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    s = min(1.0, s * COLOR_SAT_BOOST)
    v = min(1.0, max(0.0, COLOR_VAL_PIVOT + (v - COLOR_VAL_PIVOT)
                       * COLOR_VAL_CONTRAST))
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    a = color[3] if len(color) > 3 else 1.0
    return (_lin(r), _lin(g), _lin(b), a)


def make_mat(name, color, rough=0.85, emission=None, emission_strength=1.0):
    """Principled BSDF 纯色材质（Blender 原生节点，零外部依赖）???"""
    if len(color) == 3:
        color = (*color, 1.0)
    if emission is not None and len(emission) == 3:
        emission = (*emission, 1.0)
    color = boost_color(color)                       # 全局色彩对比度增???
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = color
    bsdf.inputs["Roughness"].default_value = rough
    if emission is not None:
        bsdf.inputs["Emission Color"].default_value = boost_color(emission)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return m


def build_materials(v):
    mats = dict(
        bark=make_mat("GT_Bark", v["bark"], 0.9),
        root=make_mat("GT_Root", v["root"], 0.95),
        leaf=make_mat("GT_Leaf", v["leaf"], 0.8,
                      emission=v["leaf"], emission_strength=v["leaf_glow"]),
        leaf2=make_mat("GT_Leaf2", v["leaf2"], 0.8,
                       emission=v["leaf2"], emission_strength=v["leaf_glow"]),
        accent=make_mat("GT_Accent", v["accent"], 0.75,
                        emission=v["accent"], emission_strength=v["accent_glow"]),
        moss=make_mat("GT_Moss", (0.22, 0.44, 0.12), 0.85),
        ground=make_mat("GT_Ground", (0.36, 0.38, 0.25), 0.95),
    )
    _add_bark_noise(mats["bark"])
    # 顶点色调制（COLOR_0）：色调微差???.glb 导出（材质噪声不导出???
    for key in ("bark", "root", "leaf", "leaf2", "accent", "moss"):
        _add_vcol_mul(mats[key])
    # 描边材质：纯???emission，不受光照；配合背面剔除只渲染外层黑???
    outline = make_mat("GT_Outline", (0.02, 0.02, 0.02, 1.0), rough=1.0,
                       emission=(0.02, 0.02, 0.02, 1.0), emission_strength=1.0)
    outline.use_backface_culling = True
    mats["outline"] = outline
    if v.get("fruits"):
        c = v["fruits"]["color"]
        mats["fruit"] = make_mat("GT_Fruit", c, 0.5, emission=c, emission_strength=1.0)
        _add_vcol_mul(mats["fruit"])
    if v.get("crystals"):
        c = v["crystals"]["color"]
        mats["crystal"] = make_mat("GT_Crystal", c, 0.25, emission=c, emission_strength=1.0)
        _add_vcol_mul(mats["crystal"])
    return mats


def _add_bark_noise(mat):
    """树皮程序化凹凸：低频大裂???+ 高频细纹（尺度适配小树）???"""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    noise1 = nt.nodes.new("ShaderNodeTexNoise")
    noise1.inputs["Scale"].default_value = 12.0
    noise1.inputs["Detail"].default_value = 8.0
    noise2 = nt.nodes.new("ShaderNodeTexNoise")
    noise2.inputs["Scale"].default_value = 45.0
    noise2.inputs["Detail"].default_value = 4.0
    mix = nt.nodes.new("ShaderNodeMixRGB")
    mix.blend_type = "MULTIPLY"
    mix.inputs["Fac"].default_value = 0.6
    nt.links.new(noise1.outputs["Fac"], mix.inputs[1])
    nt.links.new(noise2.outputs["Fac"], mix.inputs[2])
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.5
    bump.inputs["Distance"].default_value = 0.02
    nt.links.new(mix.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])


# ---------------------------------------------------------------- 顶点色噪???# 注意：glTF 导出器不导出程序化材质噪声（Noise Texture / Bump），
# 要让色调微差???.glb 生效，必须写入顶点色层（导出???glTF COLOR_0）???
def _hash3(i, j, k, seed=0):
    """整数哈希 ???[-1,1]。纯整数运算，跨进程完全可复现???"""
    n = (i * 0x27D4EB2D) ^ (j * 0x165667B1) ^ (k * 0x9E3779B1) ^ (seed * 0x85EBCA6B)
    n &= 0xFFFFFFFF
    n = ((n ^ (n >> 15)) * 0x2C1B3C6D) & 0xFFFFFFFF
    n = ((n ^ (n >> 12)) * 0x297A2D39) & 0xFFFFFFFF
    n ^= n >> 15
    return (n / 4294967295.0) * 2.0 - 1.0


def _vnoise3(x, y, z, seed=0):
    """确定???3D value noise（三线???+ smoothstep）???
    替代 mathutils.noise.noise_vector：后者跨 Blender 进程不可复现
    （实测同一坐标两次运行哈希不同），会让???seed 两次导出 sha256 不一致???    """
    fi, fj, fk = math.floor(x), math.floor(y), math.floor(z)
    fx, fy, fz = x - fi, y - fj, z - fk
    ux = fx * fx * (3.0 - 2.0 * fx)
    uy = fy * fy * (3.0 - 2.0 * fy)
    uz = fz * fz * (3.0 - 2.0 * fz)
    i, j, k = int(fi), int(fj), int(fk)
    c000 = _hash3(i, j, k, seed)
    c100 = _hash3(i + 1, j, k, seed)
    c010 = _hash3(i, j + 1, k, seed)
    c110 = _hash3(i + 1, j + 1, k, seed)
    c001 = _hash3(i, j, k + 1, seed)
    c101 = _hash3(i + 1, j, k + 1, seed)
    c011 = _hash3(i, j + 1, k + 1, seed)
    c111 = _hash3(i + 1, j + 1, k + 1, seed)
    x00 = c000 + (c100 - c000) * ux
    x10 = c010 + (c110 - c010) * ux
    x01 = c001 + (c101 - c001) * ux
    x11 = c011 + (c111 - c011) * ux
    y0 = x00 + (x10 - x00) * uy
    y1 = x01 + (x11 - x01) * uy
    return y0 + (y1 - y0) * uz


def _apply_vcol(mesh, amp, scale, off=0.0):
    """按顶点位???fBm 噪声写入 `Col` 顶点色层（围???1.0 的亮度微差）???
    写入 POINT 域的 FLOAT_COLOR，材质端「顶点色 × 本色」调制基础色???    导出后为 glTF COLOR_0，Blender 预览???Godot 内效果一致???    """
    if amp <= 0.0 or len(mesh.vertices) == 0:
        return
    ca = mesh.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
    ph = (off * 0.7, off * 1.3, off * 2.1)
    for i, vert in enumerate(mesh.vertices):
        n = _vnoise3(vert.co.x * scale + ph[0], vert.co.y * scale + ph[1],
                     vert.co.z * scale + ph[2], 7)
        f = 1.0 + n * amp
        ca.data[i].color = (f, f, f, 1.0)


def _add_vcol_mul(mat):
    """材质端：顶点???× 本色 ???Base Color（顶点色层缺失时退化为本色）???"""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    base = tuple(bsdf.inputs["Base Color"].default_value)
    vcol = nt.nodes.new("ShaderNodeVertexColor")
    vcol.layer_name = "Col"
    mix = nt.nodes.new("ShaderNodeMixRGB")
    mix.blend_type = "MULTIPLY"
    mix.inputs["Fac"].default_value = 1.0
    mix.inputs[1].default_value = base
    nt.links.new(vcol.outputs["Color"], mix.inputs[2])
    nt.links.new(mix.outputs["Color"], bsdf.inputs["Base Color"])


def _vcol_mul_info(mat):
    """识别 Base Color ???[BrightContrast] ???MixRGB(MULTIPLY: VertexColor'Col' × 常量本色)???
    允许 Base Color ???MixRGB 之间存在 BrightContrast/Gamma/HueSat 等单输入
    色调节点（全局对比度增益会插入 BrightContrast）???    返回 (vertex_color_node, mix_node, base_rgba)；不匹配返回 None???    """
    if mat is None or not mat.use_nodes:
        return None
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    if bsdf is None or not bsdf.inputs["Base Color"].is_linked:
        return None
    # 回溯穿过色调节点，找??? MixRGB(MULTIPLY)
    node = bsdf.inputs["Base Color"].links[0].from_node
    while node is not None and node.type != "MIX_RGB":
        if node.type in ("BRIGHTCONTRAST", "BRIGHT_CONTRAST", "GAMMA", "HUE_SAT", "CURVE_RGB", "CURVES"):
            cin = node.inputs.get("Color")
            if cin is None or not cin.is_linked:
                return None
            node = cin.links[0].from_node
        else:
            return None
    if node is None or node.type != "MIX_RGB" or node.blend_type != "MULTIPLY":
        return None
    vc_node = None
    base = None
    for k in (1, 2):
        sock = node.inputs[k]
        if sock.is_linked:
            fn = sock.links[0].from_node
            if fn.type == "VERTEX_COLOR" and fn.layer_name == "Col":
                vc_node = fn
        else:
            base = tuple(sock.default_value)
    if vc_node is None or base is None:
        return None
    return vc_node, node, base


def flatten_vcol_for_export():
    """导出前把「白色微差顶点色 × 本色」烘焙进 Col 层，材质???VertexColor 直连???
    glTF 导出器不识别 MixRGB 乘法：Base Color 被乘法占用时本色丢失
    （baseColorFactor 不写入），???COLOR_0 只是白色微差 ???Godot 白模???    烘焙???COLOR_0 即最终色，直连节点导出器可识别；预览渲染不走此函数???    """
    # 第一趟：收集每个材质的本???
    base_by_mat = {}
    for mat in bpy.data.materials:
        info = _vcol_mul_info(mat)
        if info:
            base_by_mat[mat.name] = info[2]
    # 第二趟：按材???slot 烘焙顶点（描边壳等其???slot 的白???Col 不动???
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
    # 第三趟：乘法节点改直连（每材质仅一次）
    for mat in bpy.data.materials:
        info = _vcol_mul_info(mat)
        if info is None:
            continue
        vc, mix, _base = info
        nt = mat.node_tree
        bsdf = nt.nodes.get("Principled BSDF")
        nt.links.new(vc.outputs["Color"], bsdf.inputs["Base Color"])
        nt.nodes.remove(mix)


# ================================================================ 场景清理

def clear_scene():
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.curves, bpy.data.materials,
                 bpy.data.lights, bpy.data.cameras):
        for block in list(coll):
            coll.remove(block)


# ================================================================ 批处理几???
class MeshBatch:
    """同材质几何合并：flush 时每材质只建 1 个对象???
    顶点加入时按 loc/scale/rz 变换好，对象无变换，包围盒即真实包围盒???    """

    def __init__(self, vcol_amp=0.0, vcol_scale=5.0):
        self.groups = {}
        self.vcol_amp = vcol_amp
        self.vcol_scale = vcol_scale

    def add(self, mat, verts, faces, loc=(0.0, 0.0, 0.0),
            scale=(1.0, 1.0, 1.0), rz=0.0):
        g = self.groups.setdefault(mat.name, {"mat": mat, "verts": [], "faces": []})
        off = len(g["verts"])
        c, s = math.cos(rz), math.sin(rz)
        for v in verts:
            x = v[0] * scale[0]
            y = v[1] * scale[1]
            z = v[2] * scale[2]
            if rz:
                x, y = x * c - y * s, x * s + y * c
            g["verts"].append((x + loc[0], y + loc[1], z + loc[2]))
        for f in faces:
            g["faces"].append(tuple(i + off for i in f))

    def flush(self):
        objs = []
        for key, g in self.groups.items():
            mesh = bpy.data.meshes.new("GT_M_" + key)
            mesh.from_pydata(g["verts"], [], g["faces"])
            mesh.update()
            _apply_vcol(mesh, self.vcol_amp, self.vcol_scale)
            mesh.materials.append(g["mat"])
            obj = bpy.data.objects.new("GT_M_" + key, mesh)
            bpy.context.scene.collection.objects.link(obj)
            objs.append(obj)
        self.groups.clear()
        return objs


class CurveBatch:
    """同材质曲线合并：多段 spline 进同一???curve 数据???
    bevel_depth 固定 1.0，绝对半径写???bezier_point.radius???    """

    def __init__(self, name, bevel_res):
        self.name = name
        self.bevel_res = bevel_res
        self.splines = []

    def add(self, points, radii):
        self.splines.append((points, radii))

    def finish(self, mat):
        cd = bpy.data.curves.new(self.name, type='CURVE')
        cd.dimensions = '3D'
        cd.bevel_depth = 1.0
        cd.bevel_resolution = self.bevel_res
        cd.fill_mode = 'FULL'
        for points, radii in self.splines:
            sp = cd.splines.new('BEZIER')
            sp.bezier_points.add(len(points) - 1)
            for i, (co, r) in enumerate(zip(points, radii)):
                bp = sp.bezier_points[i]
                bp.co = co
                bp.handle_left_type = 'AUTO'
                bp.handle_right_type = 'AUTO'
                bp.radius = r
        cd.materials.append(mat)
        obj = bpy.data.objects.new(self.name, cd)
        bpy.context.scene.collection.objects.link(obj)
        self.splines.clear()
        return obj


def curves_to_mesh(curve_obj):
    """曲线对象 ???mesh 对象（to_mesh + bmesh，不???bpy.ops）???"""
    depsgraph = bpy.context.evaluated_depsgraph_get()
    eval_mesh = curve_obj.to_mesh(depsgraph=depsgraph)
    bm = bmesh.new()
    bm.from_mesh(eval_mesh)
    bm.normal_update()
    new_mesh = bpy.data.meshes.new(curve_obj.name)
    bm.to_mesh(new_mesh)
    bm.free()
    curve_obj.to_mesh_clear()

    new_obj = bpy.data.objects.new(curve_obj.name, new_mesh)
    new_obj.matrix_world = curve_obj.matrix_world.copy()
    for mat in curve_obj.data.materials:
        new_mesh.materials.append(mat)

    coll = curve_obj.users_collection[0]
    coll.objects.link(new_obj)
    coll.objects.unlink(curve_obj)
    bpy.data.objects.remove(curve_obj, do_unlink=True)
    return new_obj


def add_inverted_hull(mesh_obj, outline_mat, width):
    """Inverted Hull 反壳描边：顶点沿法线外移 width ???面绕序翻??????黑色材质???
    描边壳与???mesh 共对象的两个材质槽，导出 .glb 时描边几何内置其中???    重建 mesh 后补回顶点色层（色彩噪声），避免描边导致顶点色丢失???    """
    bm = bmesh.new()
    bm.from_mesh(mesh_obj.data)
    bm.normal_update()

    # 备份顶点色层（重???mesh 会丢失）
    prev_ca = mesh_obj.data.color_attributes.get("Col")
    prev_cols = [tuple(d.color) for d in prev_ca.data] if prev_ca else None

    verts = [v.co.copy() for v in bm.verts]
    norms = [v.normal.copy() for v in bm.verts]
    n = len(verts)
    outline_verts = [v + no * width for v, no in zip(verts, norms)]

    faces = [[v.index for v in f.verts] for f in bm.faces]
    outline_faces = [list(reversed(f)) for f in faces]
    bm.free()

    all_verts = verts + outline_verts
    all_faces = faces + [tuple(i + n for i in f) for f in outline_faces]

    mesh = bpy.data.meshes.new(mesh_obj.name + "_outlined")
    mesh.from_pydata(all_verts, [], all_faces)
    mesh.update()

    # 重建后补回顶点色层：本体顶点沿用原色，描边顶点给???
    if prev_cols:
        ca = mesh.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
        for i in range(len(all_verts)):
            ca.data[i].color = (prev_cols[i] if i < n else (1.0, 1.0, 1.0, 1.0))

    mesh.materials.append(mesh_obj.data.materials[0] if mesh_obj.data.materials else None)
    mesh.materials.append(outline_mat)

    for i in range(len(faces), len(all_faces)):
        mesh.polygons[i].material_index = 1

    old = mesh_obj.data
    mesh_obj.data = mesh
    if old.users == 0:
        bpy.data.meshes.remove(old)
    return mesh_obj


# ================================================================ 基础几何（纯数据???
def sphere_geo(lat=6, lon=8):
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
            # 绕序必须朝外???a,d,c,b) 顺时针，否则法线朝内导致
            # Inverted Hull 描边壳缩进体内完全失效（???game_grass.py 同源缺陷???
            faces.append((a, d, c, b))
    return verts, faces


def icosphere_geo(subdiv=1):
    """二十面体球：面分布均匀，无 UV 球两极汇聚???"""
    t = (1.0 + math.sqrt(5.0)) / 2.0
    verts = [
        (-1, t, 0), (1, t, 0), (-1, -t, 0), (1, -t, 0),
        (0, -1, t), (0, 1, t), (0, -1, -t), (0, 1, -t),
        (t, 0, -1), (t, 0, 1), (-t, 0, -1), (-t, 0, 1),
    ]
    verts = [tuple(vi / math.sqrt(v[0]**2 + v[1]**2 + v[2]**2) for vi in v)
             for v in verts]
    faces = [
        (0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11),
        (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
        (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9),
        (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1),
    ]
    for _ in range(subdiv):
        mid_cache = {}
        new_faces = []
        def mid(a, b):
            key = (min(a, b), max(a, b))
            if key in mid_cache:
                return mid_cache[key]
            va, vb = verts[a], verts[b]
            m = ((va[0]+vb[0])*0.5, (va[1]+vb[1])*0.5, (va[2]+vb[2])*0.5)
            l = math.sqrt(m[0]**2 + m[1]**2 + m[2]**2)
            m = (m[0]/l, m[1]/l, m[2]/l)
            verts.append(m)
            idx = len(verts) - 1
            mid_cache[key] = idx
            return idx
        for a, b, c in faces:
            ab, bc, ca = mid(a, b), mid(b, c), mid(c, a)
            new_faces.extend([(a, ab, ca), (b, bc, ab), (c, ca, bc), (ab, bc, ca)])
        faces = new_faces
    return verts, faces


def octa_geo():
    """八面体（晶体碎片），法线朝外???"""
    verts = [(0, 0, 1), (1, 0, 0), (0, 1, 0), (-1, 0, 0), (0, -1, 0), (0, 0, -1)]
    faces = [(0, 1, 2), (0, 2, 3), (0, 3, 4), (0, 4, 1),
             (5, 2, 1), (5, 3, 2), (5, 4, 3), (5, 1, 4)]
    return verts, faces


def add_sphere(batch, mat, loc, scale, lat=6, lon=8):
    batch.add(mat, *sphere_geo(lat, lon), loc=loc, scale=scale)


_ICOSPHERE_CACHE = None


def add_icosphere(batch, mat, loc, scale):
    global _ICOSPHERE_CACHE
    if _ICOSPHERE_CACHE is None:
        _ICOSPHERE_CACHE = icosphere_geo(subdiv=1)
    batch.add(mat, *_ICOSPHERE_CACHE, loc=loc, scale=scale)


# ================================================================ 曲线建模

def _twist(t, phase, amps):
    """三频正弦叠加，整体乘 t 让基部位移为 0???"""
    return (math.sin(t * math.pi * 1.3 + phase[0]) * amps[0]
            + math.sin(t * math.pi * 2.7 + phase[1]) * amps[1]
            + math.sin(t * math.pi * 4.8 + phase[2]) * amps[2]) * t


def make_trunk(rng, curves):
    """主干??? 段采样的扭曲 Bezier 曲线，底部粗、顶部细???"""
    h = PARAMS["trunk_h"]
    bevel = PARAMS["trunk_bevel"]
    ph_x = [rng.uniform(0, 6.283) for _ in range(3)]
    ph_y = [rng.uniform(0, 6.283) for _ in range(3)]
    amps = PARAMS["amp"]
    segs = 8
    pts, radii = [], []
    for i in range(segs + 1):
        t = i / segs
        x = _twist(t, ph_x, amps)
        y = _twist(t, ph_y, amps)
        pts.append(Vector((x, y, h * t)))
        radii.append(bevel * (1.15 - 0.62 * t))   # 基部微扩，顶??? 0.53*bevel
    curves.add(pts, radii)
    return pts


def make_roots(rng, curves):
    """根部撑脚：从主干基部向外弧线落地（小树比例）???"""
    n = PARAMS["n_roots"]
    bevel = PARAMS["root_bevel"]
    r_base = PARAMS["trunk_bevel"]
    for k in range(n):
        a = 2.0 * math.pi * k / n + rng.uniform(-0.25, 0.25)
        ux, uy = math.cos(a), math.sin(a)
        reach = r_base * rng.uniform(2.2, 3.4)
        pts = [
            Vector((ux * r_base * 0.7, uy * r_base * 0.7, 0.22)),
            Vector((ux * reach * 0.55, uy * reach * 0.55, 0.06)),
            Vector((ux * reach, uy * reach, 0.01)),
        ]
        curves.add(pts, [bevel * r for r in (0.9, 0.5, 0.12)])


# ================================================================ 空间殖民算法

def _sample_ellipsoid(rng, center, rx, ry, rz):
    """椭球内均匀采样一个点???"""
    u = rng.random()
    v = rng.random()
    theta = 2.0 * math.pi * u
    phi = math.acos(2.0 * v - 1.0)
    r = rng.uniform(0.3, 1.0) ** (1.0 / 3.0)
    return Vector((
        center[0] + r * rx * math.sin(phi) * math.cos(theta),
        center[1] + r * ry * math.sin(phi) * math.sin(theta),
        center[2] + r * rz * math.cos(phi),
    ))


def space_colonization(rng, origin, canopy_center, canopy_size, curves):
    """空间殖民算法（Runions 2007??? 管道模型粗细，生成自然树冠???"""
    rx, ry, rz = canopy_size
    cfg = PARAMS["sc"]

    # 吸引子避开主干轴线，防止叶???枝条裹干形成鼓包
    attractors = []
    guard = 0
    while len(attractors) < cfg["n_attractors"] and guard < cfg["n_attractors"] * 20:
        guard += 1
        a = _sample_ellipsoid(rng, canopy_center, rx, ry, rz)
        if math.hypot(a.x, a.y) < 0.50:
            continue
        attractors.append(a)

    # 桥接吸引子：初始节点附近必有点火吸引子，避免 seed 相关的生长死???
    if attractors:
        nearest = min((a - origin).length for a in attractors)
        if nearest > cfg["influence_dist"] * 0.8:
            for k in range(8):
                ang = 2.0 * math.pi * k / 8
                attractors.append(origin + Vector(
                    (math.cos(ang) * 0.9, math.sin(ang) * 0.9, 0.7)))

    nodes = []
    for k in range(cfg["n_initial"]):
        a = 2.0 * math.pi * k / cfg["n_initial"] + rng.uniform(-0.3, 0.3)
        d = Vector((math.cos(a), math.sin(a), cfg["initial_up"])).normalized()
        nodes.append({"pos": origin.copy(), "dir": d, "parent": None,
                      "children": [], "depth": 0})

    for _ in range(cfg["max_iter"]):
        if not attractors:
            break
        influenced = {}
        for att in attractors:
            best, best_d = None, cfg["influence_dist"]
            for node in nodes:
                d = (att - node["pos"]).length
                if d < best_d:
                    best_d, best = d, node
            if best is not None:
                influenced.setdefault(id(best), []).append(att)
        if not influenced:
            break

        new_nodes = []
        for node in nodes:
            atts = influenced.get(id(node), [])
            if not atts:
                continue
            avg_dir = Vector((0, 0, 0))
            for att in atts:
                avg_dir += (att - node["pos"]).normalized()
            avg_dir = avg_dir.normalized()
            avg_dir = (avg_dir + Vector((0, 0, cfg["up_bias"]))).normalized()
            avg_dir = (avg_dir * 0.85 + node["dir"] * 0.15).normalized()

            new_pos = node["pos"] + avg_dir * cfg["step"]
            drop = Vector((0, 0, -cfg["gravity"] * (new_pos - origin).length))
            new_pos += drop * 0.02

            nn = {"pos": new_pos, "dir": avg_dir, "parent": node,
                  "children": [], "depth": node["depth"] + 1}
            node["children"].append(nn)
            new_nodes.append(nn)
        nodes.extend(new_nodes)

        attractors = [a for a in attractors
                      if all((a - n["pos"]).length >= cfg["kill_dist"]
                             for n in new_nodes)]

    # 管道模型：radius² = Σ(children radius²)，从叶向根回???
    leaf_r = cfg["leaf_radius"]
    for node in nodes:
        if not node["children"]:
            node["radius"] = leaf_r
    for _ in range(cfg["max_iter"]):
        done = True
        for node in nodes:
            if "radius" in node:
                continue
            if all("radius" in c for c in node["children"]):
                r2 = sum(c["radius"] ** 2 for c in node["children"])
                node["radius"] = math.sqrt(r2) * cfg["radius_fat"]
            else:
                done = False
        if done:
            break
    for node in nodes:
        if node["parent"] is None and "radius" not in node:
            node["radius"] = cfg["root_radius"]

    # 输出曲线???+ 收集叶点
    leaf_points = []
    for node in nodes:
        if node["parent"] is not None:
            s, e = node["parent"]["pos"], node["pos"]
            mid = s.lerp(e, 0.5)
            seg_dir = (e - s).normalized()
            tmp = Vector((0, 0, 1)) if abs(seg_dir.z) < 0.9 else Vector((1, 0, 0))
            bend_axis = seg_dir.cross(tmp).normalized()
            bend = bend_axis * rng.uniform(-0.4, 0.4) * (e - s).length
            curves.add([s, mid + bend, e],
                       [node["parent"]["radius"],
                        (node["parent"]["radius"] + node["radius"]) * 0.5,
                        node["radius"]])
        if not node["children"]:
            leaf_points.append(node["pos"])
    return leaf_points


def _grow_leaves(leaf_points, rng, mats, mesh, v):
    """末端叶团：icosphere + 异色点睛，尺度适配小树???"""
    r_lo, r_hi = PARAMS["leaf_r"]
    spread = PARAMS["leaf_sub"]
    for p in leaf_points:
        n = rng.randint(4, 7)
        for _ in range(n):
            off = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1),
                          rng.uniform(-0.6, 0.9))) * rng.uniform(1.5, 3.0) * spread
            r = rng.uniform(r_lo, r_hi)
            roll = rng.random()
            if roll < v["accent_p"]:
                mat = mats["accent"]
            elif roll < 0.5 + v["accent_p"] * 0.5:
                mat = mats["leaf"]
            else:
                mat = mats["leaf2"]
            add_icosphere(mesh, mat, tuple(p + off),
                          (r, r, r * rng.uniform(0.75, 0.95)))


# ================================================================ 现实树种

# 泪滴叶片（局部坐标：x=长度方向，y=宽度，z=微折叠），单位比???
_CARD = [
    (0.00, 0.00, 0.00),
    (0.30, 0.42, 0.10),
    (0.72, 0.34, -0.06),
    (1.00, 0.00, 0.06),
    (0.72, -0.34, -0.06),
    (0.30, -0.42, 0.10),
]
_CARD_FACE = [(0, 1, 2, 3, 4, 5)]


def _frame(dirv):
    """由方向向量构建正交基 (x=dir, y, z)???"""
    tmp = Vector((0, 0, 1)) if abs(dirv.z) < 0.9 else Vector((1, 0, 0))
    side = dirv.cross(tmp).normalized()
    up = side.cross(dirv).normalized()
    return dirv, side, up


def _pick_leaf_mat(rng, mats, v):
    roll = rng.random()
    if roll < v["accent_p"]:
        return mats["accent"]
    if roll < 0.5 + v["accent_p"] * 0.5:
        return mats["leaf"]
    return mats["leaf2"]


def _place_card(mesh, rng, mats, v, base, dirv, length, w_ratio):
    """???base 处按 dirv 摆一片泪滴叶卡片（含随机宽度比例）???"""
    ux, sx, vx = _frame(dirv)
    L = length
    W = L * w_ratio
    local = [(x * L, y * W, z * W) for x, y, z in _CARD]
    wv = [tuple(base + ux * lx + sx * ly + vx * lz) for lx, ly, lz in local]
    mesh.add(_pick_leaf_mat(rng, mats, v), wv, _CARD_FACE)


def _leaves_faceted(tips, rng, mats, mesh, v):
    """棱面碎块叶团：subdiv2 icosphere + 逐顶点随机位??????不规则低模块???"""
    verts0, faces0 = icosphere_geo(subdiv=2)
    n_blob = 0
    for tp in tips:
        for _ in range(rng.randint(3, 5)):
            off = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1),
                          rng.uniform(-0.5, 0.8))) * rng.uniform(0.08, 0.22)
            r = rng.uniform(0.17, 0.32)
            amp = rng.uniform(0.14, 0.42)
            lrng = random.Random(rng.getrandbits(32))
            dv = [1.0 + lrng.uniform(-amp, amp) for _ in verts0]
            vts = [tuple(c * d for c, d in zip(base, dv)) for base in verts0]
            mesh.add(_pick_leaf_mat(rng, mats, v), vts, faces0,
                     loc=tuple(tp + off),
                     scale=(r, r, r * rng.uniform(0.72, 0.95)))
            n_blob += 1
    return n_blob


def _leaves_cards(tips, rng, mats, mesh, v):
    """叶卡片扇：每个枝梢辐射若干扁平叶片（樱花/棕榈共用）???"""
    l_lo, l_hi = PARAMS.get("card_l", (0.42, 0.64))
    n_card = 0
    for tp in tips:
        for _ in range(rng.randint(10, 15)):
            d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1),
                        rng.uniform(-0.7, 0.6))).normalized()
            base = tp + Vector((rng.uniform(-0.10, 0.10),
                                rng.uniform(-0.10, 0.10),
                                rng.uniform(-0.08, 0.12)))
            _place_card(mesh, rng, mats, v, base, d,
                        rng.uniform(l_lo, l_hi), rng.uniform(0.50, 0.75))
            n_card += 1
    return n_card


def _leaves_scatter(segments, tips, rng, mats, mesh, v, z_min=0.0):
    """单叶散布：枝梢叶云簇为主 + 外段树枝垂挂为辅（leaf_droop 控制下垂）???"""
    seg_hi = [s for s in segments
              if (s[0].z + s[2].z) * 0.5 >= z_min - 0.25] or segments
    droop = PARAMS.get("leaf_droop", 0.0)
    n_leaf = 0
    for _ in range(820):
        if seg_hi and rng.random() < 0.4:
            s, m, e = seg_hi[rng.randrange(len(seg_hi))]
            t = rng.uniform(0.65, 1.0)
            pos = s * ((1 - t) ** 2) + m * (2 * (1 - t) * t) + e * (t * t)
            pos += Vector((rng.uniform(-0.10, 0.10),
                           rng.uniform(-0.10, 0.10),
                           rng.uniform(-0.14, 0.02)))
        else:
            pos = tips[rng.randrange(len(tips))] + Vector((
                rng.uniform(-0.32, 0.32), rng.uniform(-0.32, 0.32),
                rng.uniform(-0.24 - droop, 0.30 - droop * 0.5)))
        for _ in range(rng.randint(2, 4)):
            d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1),
                        rng.uniform(-0.7, 0.7))).normalized()
            _place_card(mesh, rng, mats, v, pos, d,
                        rng.uniform(0.15, 0.23), rng.uniform(0.55, 0.75))
            n_leaf += 1
    return n_leaf


# ---------------------------------------------------------------- 专属树形构建???
def _build_pine(rng, mats, mesh, bark_curves):
    """松树：轮生枝 ???主干分层枝圈，下层下垂、上层上翘，锥形轮廓???"""
    p = PARAMS
    S = p.get("scale", 1.0)
    h = p["trunk_h"]
    bevel = p["trunk_bevel"]
    ph = [rng.uniform(0, 6.283) for _ in range(2)]
    segs = 8
    pts, radii = [], []
    for i in range(segs + 1):
        t = i / segs
        pts.append(Vector((math.sin(t * 3.1 + ph[0]) * 0.05 * S * t,
                           math.cos(t * 2.3 + ph[1]) * 0.04 * S * t, h * t)))
        radii.append(bevel * (1.10 - 0.55 * t))
    bark_curves.add(pts, radii)

    leaf_pts = []
    z0, z1 = h * 0.30, h * 0.92
    n_whorl = 7
    for w in range(n_whorl):
        frac = w / (n_whorl - 1)
        z = z0 + (z1 - z0) * frac
        L = (1.15 * (1 - 0.72 * frac) + 0.25) * S
        n_b = 6 if w % 2 == 0 else 5
        for k in range(n_b):
            a = 2 * math.pi * k / n_b + (math.pi / n_b if w % 2 else 0) \
                + rng.uniform(-0.10, 0.10)
            ux, uy = math.cos(a), math.sin(a)
            droop = -0.16 + 0.30 * frac
            s = Vector((ux * 0.16 * S, uy * 0.16 * S, z))
            m1 = Vector((ux * L * 0.45, uy * L * 0.45, z + droop * L * 0.3 + 0.08 * S))
            e = Vector((ux * L, uy * L, z + droop * L + rng.uniform(0.0, 0.14) * S))
            bark_curves.add([s, m1, e],
                            [0.050 * S * (1 - 0.4 * frac), 0.028 * S, 0.011 * S])
            for j in range(rng.randint(2, 3)):
                tt = min(0.55 + 0.45 * j / 2 + rng.uniform(-0.05, 0.05), 1.0)
                pos = s * ((1 - tt) ** 2) + m1 * (2 * (1 - tt) * tt) + e * (tt * tt)
                off = Vector((rng.uniform(-0.10, 0.10) * S,
                              rng.uniform(-0.10, 0.10) * S,
                              rng.uniform(-0.12, 0.12) * S))
                r = rng.uniform(0.11, 0.19) * (1 - 0.35 * frac) * S
                mat = mats["leaf"] if rng.random() < 0.6 else mats["leaf2"]
                add_icosphere(mesh, mat, tuple(pos + off), (r, r, r * 0.8))
                leaf_pts.append(pos)

    # 顶梢
    top = pts[-1]
    bark_curves.add([top, top * Vector((0.5, 0.5, 1.0)) + Vector((0, 0, h * 0.05)),
                     Vector((0, 0, h * 1.06))], [0.02 * S, 0.015 * S, 0.010 * S])
    for _ in range(3):
        r = rng.uniform(0.12, 0.17) * S
        pos = Vector((rng.uniform(-0.10, 0.10) * S, rng.uniform(-0.10, 0.10) * S,
                      h * rng.uniform(0.96, 1.04)))
        add_icosphere(mesh, mats["leaf"], tuple(pos), (r, r, r * 0.85))
    return leaf_pts


def _build_palm(rng, mats, mesh, bark_curves):
    """棕榈 v3：真羽状叶。弯干 + 叶痕环 + 两轮共 18 片羽叶（每片 2x13 小叶）+ 纤维冠鞘。

    旧版只有 9 根叶脉、每根 9 对整片叶子，读作苏铁。新版要点：
    1) 干高 9.5-12 m（旧 5 m），底粗上细，S 形微弯 + 随机倾向；
    2) 羽叶分两轮：上轮 11 片上扬、下轮 7 片外张下垂，叶尖自然下垂；
    3) 小叶沿叶轴排布，长度按 t 呈纺锤形（中段最长），左右交替略微前后错开，
       让叶片在侧视时是"梳子"而不是"平板"；
    4) 冠部套一段膨大的纤维鞘（比叶轴粗一圈的短管），遮挡叶柄交接点。
    """
    S = PARAMS.get("scale", 1.0)
    H = rng.uniform(9.5, 12.0) * S
    lean_a = rng.uniform(0.0, 6.283)
    lean = rng.uniform(0.55, 1.15) * S
    segs = 14
    pts, radii = [], []
    for i in range(segs + 1):
        t = i / segs
        bend = (t ** 1.7) * lean
        x = math.cos(lean_a) * bend + math.sin(t * 3.1) * 0.10 * S * t
        y = math.sin(lean_a) * bend + math.cos(t * 2.7) * 0.10 * S * t
        pts.append(Vector((x, y, H * t)))
        ring = 1.0 + 0.045 * math.sin(t * segs * math.pi)
        radii.append(rng.uniform(0.20, 0.25) * S * (1.0 - 0.46 * t) * ring)
    bark_curves.add(pts, radii)
    crown = pts[-1]

    # 冠鞘：膨大短管，遮住叶柄根部
    shaft_top = crown + Vector((0, 0, 0.34 * S))
    bark_curves.add([crown - Vector((0, 0, 0.30 * S)), crown, shaft_top],
                    [0.20 * S, 0.26 * S, 0.19 * S])

    leaf_pts = []
    fronds = []
    for k in range(11):
        fronds.append((2 * math.pi * k / 11 + rng.uniform(-0.10, 0.10),
                       rng.uniform(0.55, 1.00), 1))     # 上轮：上扬
    for k in range(7):
        fronds.append((2 * math.pi * k / 7 + 0.31 + rng.uniform(-0.12, 0.12),
                       rng.uniform(-0.28, 0.10), 0))    # 下轮：外张/微垂
    for a, tilt, upper in fronds:
        ux, uy = math.cos(a), math.sin(a)
        L = rng.uniform(2.5, 3.3) * S
        rise = (0.95 if upper else 0.35) * S * rng.uniform(0.8, 1.2)
        droop = rng.uniform(0.7, 1.5) * S * (1.0 if upper else 1.85)
        base = shaft_top + Vector((ux * 0.06 * S, uy * 0.06 * S, 0.02 * S))
        mid = base + Vector((ux * L * 0.46, uy * L * 0.46, rise))
        tip = base + Vector((ux * L, uy * L, rise - droop))
        bark_curves.add([base, mid, tip], [0.046 * S, 0.019 * S, 0.005 * S])
        n_l = 13
        for j in range(n_l):
            tt = 0.06 + 0.88 * j / (n_l - 1)
            pos = base * ((1 - tt) ** 2) + mid * (2 * (1 - tt) * tt) + tip * (tt * tt)
            tan = ((mid - base) * (2 * (1 - tt)) + (tip - mid) * (2 * tt)).normalized()
            side = tan.cross(Vector((ux, uy, 0))).normalized()
            # 纺锤形：中段最长，根/尖短
            lf = (0.34 + 0.74 * math.sin(math.pi * min(1.0, 0.16 + tt))) * S
            lf *= rng.uniform(0.86, 1.10)
            lw = rng.uniform(0.125, 0.165)
            for sgn in (1, -1):
                d = (side * sgn * 0.86 + Vector((0, 0, -0.50 - 0.42 * tt))
                     + tan * 0.22 * sgn).normalized()
                _place_card(mesh, rng, mats, VARIANTS["palm"],
                            pos + side * sgn * 0.02 * S, d, lf, lw)
            leaf_pts.append(pos)
    return leaf_pts


# ---------------------------------------------------------------- 树种注册???# variant : 引用的调色板 builder : trunk/sc/pine/palm 生成方案
# foliage : sc 树冠的叶片技???       hull    : 叶团是否加反壳描???#           （cards/scatter 为开放面片，绝不能加反壳 ??? hull=False???# form    : 树形覆盖（含 sc 子覆盖）

SPECIES = {
    "pine": dict(variant="pine", builder="pine", hull=True,
                 form=dict(trunk_h=2.35, branch_start=0.55, n_roots=5,
                           trunk_bevel=0.13,
                           canopy_dx=0.576, canopy_dy=0.566, canopy_dz=0.43,
                           canopy_lift=0.12,
                           sc=dict(gravity=0.02, n_initial=5))),
    "willow": dict(variant="verdant", builder="sc", foliage="scatter",
                   hull=False,
                   form=dict(trunk_h=3.17, branch_start=0.50, n_roots=8,
                             canopy_dx=0.654, canopy_dy=0.654, canopy_dz=0.546,
                             canopy_lift=0.08, leaf_droop=0.45,
                             sc=dict(gravity=0.16, up_bias=0.08,
                                     n_attractors=230))),
    "oak": dict(variant="ember", builder="sc", foliage="faceted", hull=True,
                form=dict(trunk_h=3.4, branch_start=0.38, n_roots=7,
                          trunk_bevel=0.236,
                          canopy_dx=0.650, canopy_dy=0.650, canopy_dz=0.44,
                          canopy_lift=0.03,
                          sc=dict(gravity=0.05, n_initial=7))),
    "birch": dict(variant="birch", builder="sc", foliage="sphere", hull=True,
                  form=dict(trunk_h=3.6, branch_start=0.58, n_roots=4,
                            trunk_bevel=0.09,
                            canopy_dx=0.291, canopy_dy=0.326, canopy_dz=0.430,
                            canopy_lift=0.12, leaf_r=(0.13, 0.21),
                            leaf_sub=0.05,
                            sc=dict(n_attractors=280, kill_dist=0.30))),
    "cherry": dict(variant="blossom", builder="sc", foliage="cards",
                   hull=False,
                   form=dict(trunk_h=2.65, branch_start=0.48,
                             canopy_dx=0.646, canopy_dy=0.646, canopy_dz=0.479,
                             canopy_lift=0.06, card_l=(0.34, 0.52),
                             sc=dict(gravity=0.07))),
    "palm": dict(variant="palm", builder="palm", hull=False),
}


# >>> B3_SPECIES  (apply_b3.py 生成，勿手改)
SPECIES.update({
    "verdant": dict(variant="verdant", builder="sc", foliage="cards", hull=False,
                   form=dict()),
    "ember": dict(variant="ember", builder="sc", foliage="cards", hull=False,
                   form=dict()),
    "glowmoon": dict(variant="glowmoon", builder="sc", foliage="cards", hull=False,
                   form=dict()),
    "amethyst": dict(variant="amethyst", builder="sc", foliage="cards", hull=False,
                   form=dict()),
    "blossom": dict(variant="blossom", builder="sc", foliage="cards", hull=False,
                   form=dict()),
})
_B3_FORM = {
    "pine": dict(canopy_dx=0.5626, canopy_dy=0.5543, canopy_dz=0.4372),
    "birch": dict(canopy_dx=0.3067, canopy_dy=0.3401, canopy_dz=0.3855),
    "verdant": dict(canopy_dx=0.4688, canopy_dy=0.4684, canopy_dz=0.4745, canopy_lift=0.12, branch_start=0.48, n_roots=6, trunk_bevel=0.18),
    "ember": dict(canopy_dx=0.4912, canopy_dy=0.5628, canopy_dz=0.4333, canopy_lift=0.12, branch_start=0.46, n_roots=6, trunk_bevel=0.17),
    "glowmoon": dict(canopy_dx=0.4634, canopy_dy=0.5093, canopy_dz=0.4885, canopy_lift=0.14, branch_start=0.5, n_roots=5, trunk_bevel=0.16),
    "amethyst": dict(canopy_dx=0.3612, canopy_dy=0.4239, canopy_dz=0.414, canopy_lift=0.16, branch_start=0.5, n_roots=6, trunk_bevel=0.19),
    "blossom": dict(canopy_dx=0.5139, canopy_dy=0.5733, canopy_dz=0.343, canopy_lift=0.12, branch_start=0.44, n_roots=6, trunk_bevel=0.16),
}
for _k, _f in _B3_FORM.items():
    SPECIES[_k].setdefault("form", {}).update(_f)
del _k, _f, _B3_FORM
# <<< B3_SPECIES



# ================================================================ 异世界装???
def add_fruits(leaf_points, rng, mats, mesh, spec):
    """发光果实：悬在树冠外层叶点下方???"""
    n = min(spec["n"], len(leaf_points))
    if n <= 0:
        return 0
    count = 0
    for p in rng.sample(list(leaf_points), n):
        for _ in range(rng.randint(1, 2)):
            loc = p + Vector((rng.uniform(-0.15, 0.15),
                              rng.uniform(-0.15, 0.15),
                              -rng.uniform(0.16, 0.34)))
            r = rng.uniform(0.07, 0.10)
            add_sphere(mesh, mats["fruit"], tuple(loc), (r, r, r), lat=4, lon=6)
            count += 1
    return count


def add_crystals(leaf_points, rng, mats, mesh, spec, trunk_h):
    """晶体碎片：树冠外???+ 根部一簇，竖直八面体???"""
    n = min(spec["n"], len(leaf_points))
    count = 0
    if n > 0:
        for p in rng.sample(list(leaf_points), n):
            for _ in range(rng.randint(2, 4)):
                s = rng.uniform(0.08, 0.16)
                loc = p + Vector((rng.uniform(-0.22, 0.22),
                                  rng.uniform(-0.22, 0.22),
                                  rng.uniform(0.0, 0.15)))
                mesh.add(mats["crystal"], *octa_geo(), loc=tuple(loc),
                         scale=(s, s, s * rng.uniform(2.2, 3.4)),
                         rz=rng.uniform(0, 6.283))
                count += 1
    # 根部晶簇
    for _ in range(4):
        a = rng.uniform(0, 6.283)
        d = PARAMS["trunk_bevel"] * rng.uniform(1.2, 2.2)
        s = rng.uniform(0.09, 0.16)
        loc = Vector((math.cos(a) * d, math.sin(a) * d, 0.02))
        mesh.add(mats["crystal"], *octa_geo(), loc=tuple(loc),
                 scale=(s, s, s * rng.uniform(1.6, 2.6)), rz=rng.uniform(0, 6.283))
        count += 1
    return count


def add_moss(rng, mats, mesh):
    """苔藓：主干中下段小斑块???"""
    h = PARAMS["trunk_h"]
    n_patches = rng.randint(6, 14)
    for _ in range(n_patches):
        t = rng.uniform(0.05, 0.55)
        z = h * t
        a = rng.gauss(math.pi * 1.5, 0.9)
        r = PARAMS["trunk_bevel"] * (1.15 - 0.62 * t) * rng.uniform(0.85, 1.05)
        x = math.cos(a) * r
        y = math.sin(a) * r
        size = rng.uniform(0.03, 0.07)
        add_sphere(mesh, mats["moss"], (x, y, z),
                   (size, size * 0.4, size), lat=4, lon=6)


def add_ground(mats, mesh, radius):
    """地面：大扁圆盘（仅渲染预览用，导出时删除）???"""
    r, h = radius, 0.3
    verts, faces = [], []
    n = 48
    for i in range(n):
        a = 2.0 * math.pi * i / n
        verts.append((math.cos(a) * r, math.sin(a) * r, 0.0))
        verts.append((math.cos(a) * r, math.sin(a) * r, -h))
    verts.append((0, 0, 0.0))
    verts.append((0, 0, -h))
    top_c, bot_c = 2 * n, 2 * n + 1
    for i in range(n):
        j = (i + 1) % n
        a0, b0 = 2 * i, 2 * i + 1
        a1, b1 = 2 * j, 2 * j + 1
        faces.append((top_c, a0, a1))
        faces.append((bot_c, b1, b0))
        faces.append((a0, b0, b1, a1))
    mesh.add(mats["ground"], verts, faces)


# ================================================================ 相机灯光

def setup_camera_lights(bbox_z, span_xy):
    cam_data = bpy.data.cameras.new("GT_Cam")
    cam_data.lens = 44.0
    cam_data.clip_start = 0.05
    cam_data.clip_end = 500.0
    cam = bpy.data.objects.new("GT_Cam", cam_data)
    bpy.context.scene.collection.objects.link(cam)
    dist = max(span_xy, bbox_z) * 1.35 + 0.8
    a = math.radians(24.0)
    cam.location = (math.cos(a) * dist, math.sin(a) * dist, bbox_z * 0.52)
    target = Vector((0.0, 0.0, bbox_z * 0.42))
    dirv = target - cam.location
    cam.rotation_euler = dirv.to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.camera = cam

    sun_data = bpy.data.lights.new("GT_Sun", type="SUN")
    sun_data.energy = 3.0
    sun_data.color = (1.0, 0.92, 0.78)
    sun = bpy.data.objects.new("GT_Sun", sun_data)
    sun.rotation_euler = (math.radians(32), 0.0, math.radians(35))
    bpy.context.scene.collection.objects.link(sun)

    fill_data = bpy.data.lights.new("GT_Fill", type="SUN")
    fill_data.energy = 0.9
    fill_data.color = (0.65, 0.78, 1.0)
    fill = bpy.data.objects.new("GT_Fill", fill_data)
    fill.rotation_euler = (math.radians(50), 0.0, math.radians(-145))
    bpy.context.scene.collection.objects.link(fill)

    w = bpy.context.scene.world
    if w is None:
        w = bpy.data.worlds.new("GT_World")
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


def render_preview(path, res=(780, 900)):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    sc = bpy.context.scene
    engines = [i.identifier for i in
               bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
    sc.render.engine = ("BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in engines
                        else "BLENDER_EEVEE")
    try:
        sc.eevee.use_gtao = True
        sc.eevee.gtao_distance = 2.0
    except Exception:
        pass
    sc.render.resolution_x, sc.render.resolution_y = res
    # Standard 变换保持色彩饱和与明暗对比（AgX 会把饱和色压向灰白，画面发灰）；
    # 配合降低灯光强度避免高光裁剪???
    try:
        sc.view_settings.view_transform = "Standard"
    except Exception:
        pass
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


# ================================================================ 主流???

# --- 按轴缩放对齐原件包围盒（批次 2 用）-------------------------------------
# 写实管线做出来的整体尺寸与原件差 2%-9%，而 canopy_d* 与最终尺寸是非线性耦合的
# （实测：birch dx +2.1% -> X +5.5%，dz -3.1% -> Z +4.8%，方向都会反），
# 用参数迭代收不住。这里改成显式的轴向缩放：sx/sy/sz = 原件轴长 / 当前轴长，
# 应用后包围盒与原件逐轴一致，内部比例只沿轴微调（实测最大 9%，树叶冠层无法辨识）。
FIT_BBOX = {
    # 轴序 = Blender 物体轴序 (X, Y, Z)。**注意不是 glTF 的 (X, 高, 深)**：
    # 导出时 glTF 的高度取自 Blender 的 Z，所以这里第 2 位是 glTF 深度、第 3 位是 glTF 高度。
    # 数值 = 原件轴长 / 当前构建轴长（在无 fit 的构建上量的）。
    "birch":    (0.9489, 0.9244, 0.9995),
    "verdant":  (1.0059, 1.0232, 0.9878),
    "ember":    (0.9364, 0.9604, 1.0076),
    "amethyst": (1.0063, 1.0229, 0.9692),
    "blossom":  (1.0725, 1.0453, 0.9586),
    "palm":     (1.0048, 1.0657, 1.0004),
}


def _scale_scene_axes(s):
    """把场景里所有 MESH 物体按轴缩放并 apply，使包围盒对齐目标尺寸。"""
    for obj in list(bpy.context.scene.objects):
        if obj.type != 'MESH':
            continue
        obj.scale = (obj.scale.x * s[0], obj.scale.y * s[1], obj.scale.z * s[2])
    bpy.context.view_layer.update()
    for obj in list(bpy.context.scene.objects):
        if obj.type != 'MESH':
            continue
        bpy.ops.object.select_all(action='DESELECT')
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    bpy.context.view_layer.update()


def _apply_fit(species_key):
    fit = FIT_BBOX.get(species_key)
    if not fit:
        return
    _scale_scene_axes(fit)
    print("[game_tree] fit_bbox %s -> %s" % (species_key, fit))


def _measure_scene():
    """量取场景尺寸（跳过地面），返???(maxz, span_xy, n_vert)???"""
    minx = miny = minz = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or "GT_Ground" in obj.name:
            continue
        obj.data.update()
        n_vert += len(obj.data.vertices)
        for vco in obj.data.vertices:
            pco = obj.matrix_world @ vco.co
            minx = min(minx, pco.x); maxx = max(maxx, pco.x)
            miny = min(miny, pco.y); maxy = max(maxy, pco.y)
            minz = min(minz, pco.z); maxz = max(maxz, pco.z)
    return maxz, max(maxx - minx, maxy - miny), n_vert


def _render_and_export(mats, mesh, maxz, span, render_path, export_path):
    """预览渲染（临时地面渲染后移除??? 导出 .glb（导出前剔除相机/灯光/地面）???"""
    if render_path:
        ground_r = max(span * 0.8, 1.8) + 8.0   # 铺大地面填充背景
        add_ground(mats, mesh, ground_r)
        ground_objs = [o for o in mesh.flush() if "GT_Ground" in o.name]
        setup_camera_lights(maxz, span)
        render_preview(render_path)
        print(f"[game_tree] rendered {render_path}")
        for obj in ground_objs:
            bpy.data.objects.remove(obj, do_unlink=True)
    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "GT_Ground" in obj.name:
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)), exist_ok=True)
        flatten_vcol_for_export()
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[game_tree] exported {export_path}")


def _apply_scale(p, s):
    """???PARAMS 做尺度等比放???—???scale 档位系统的核心???
    三档档位???.0x 亚乔木层???~5m??? 1.6x 乔木层（5.5~8m??? 2.4x 优势木层???~12m）???    以下绝对值参数随 s 放大：trunk_h、trunk_bevel、root_bevel、amp、leaf_r???    sc.influence_dist/kill_dist/step/leaf_radius/root_radius???    outline 厚度做非线性放大（s^0.7），有上限避免大树描边过粗???    比例参数（canopy_dx/dy/dz、canopy_lift、branch_start、gravity 等）保持不变???    因为 trunk_h 放大???canopy_size = h*dx 会自动等比放大???    颜色噪声、管边数等跟尺度无关的参数也保持不变???    """
    if s == 1.0:
        p["scale"] = 1.0
        return p
    p["trunk_h"] *= s
    p["trunk_bevel"] *= s
    p["root_bevel"] *= s
    p["amp"] = tuple(a * s for a in p["amp"])
    lo, hi = p["leaf_r"]
    p["leaf_r"] = (lo * s, hi * s)
    sc = p["sc"]
    for k in ("influence_dist", "kill_dist", "step", "leaf_radius", "root_radius"):
        if k in sc:
            sc[k] *= s
    # outline 非线性：视觉上描边厚度不该随树高线性增???
    pow7 = s ** 0.7
    p["outline_bark"] = min(p["outline_bark"] * pow7, 0.035)
    p["outline_leaf"] = min(p["outline_leaf"] * pow7, 0.035)
    p["outline_moss"] = min(p["outline_moss"] * pow7, 0.020)
    p["scale"] = s
    return p


def build_tree(seed, variant_key, render_path=None, export_path=None, scale=1.0):
    """生成一棵小树。返回统???dict???"""
    global PARAMS
    v = VARIANTS[variant_key]
    p = copy.deepcopy(BASE_PARAMS)
    p.update(v["shape"])
    p = _apply_scale(p, scale)
    PARAMS = p

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[game_tree] variant={variant_key}({v['label']}) seed={seed}")

    clear_scene()
    mats = build_materials(v)

    bark_curves = CurveBatch("GT_TrunkBranches", PARAMS["trunk_bevel_res"])
    root_curves = CurveBatch("GT_Roots", PARAMS["trunk_bevel_res"])
    mesh = MeshBatch(PARAMS["color_noise_amp"], PARAMS["color_noise_scale"])

    trunk_pts = make_trunk(rng, bark_curves)
    make_roots(rng, root_curves)

    h = PARAMS["trunk_h"]
    # 分枝起点取主干中上段，避免光秃长???
    sc_origin = trunk_pts[max(1, int(len(trunk_pts) * PARAMS["branch_start"]))]
    canopy_center = trunk_pts[-1] + Vector((0, 0, h * PARAMS["canopy_lift"]))
    canopy_size = (h * PARAMS["canopy_dx"], h * PARAMS["canopy_dy"],
                   h * PARAMS["canopy_dz"])
    _hm, _wm, _dzm2 = _D2_SCALE[-1] if _D2_SCALE else (1.0, 1.0, 1.0)
    if _wm != 1.0:
        # wm squeezes the crown width (x/y), dzm stretches its thickness (z)
        _dzm = _dzm2
        canopy_size = (canopy_size[0] * _wm, canopy_size[1] * _wm, canopy_size[2] * _dzm)
    leaf_points = space_colonization(
        rng, sc_origin, canopy_center, canopy_size, bark_curves)
    # 低于树冠下沿的枝梢不长叶/不挂装饰（避免叶球粘在树干上），保留裸枝
    z_min = canopy_center.z - canopy_size[2] * 0.55
    high_tips = [p for p in leaf_points if p.z >= z_min] or leaf_points
    _grow_leaves(high_tips, rng, mats, mesh, v)

    deco = {}
    if v.get("fruits"):
        deco["fruits"] = add_fruits(high_tips, rng, mats, mesh, v["fruits"])
    if v.get("crystals"):
        deco["crystals"] = add_crystals(high_tips, rng, mats, mesh,
                                        v["crystals"], h)
    add_moss(rng, mats, mesh)

    # 曲线 ???mesh + 反壳描边（饥荒风硬约束）
    bark_obj = curves_to_mesh(bark_curves.finish(mats["bark"]))
    root_obj = curves_to_mesh(root_curves.finish(mats["root"]))
    # 曲线???mesh 后写入顶点色；随???add_inverted_hull 重建 mesh 时会自动保留 Col
    _apply_vcol(bark_obj.data, PARAMS["color_noise_amp"],
                PARAMS["color_noise_scale"], off=1.0)
    _apply_vcol(root_obj.data, PARAMS["color_noise_amp"],
                PARAMS["color_noise_scale"], off=2.0)
    add_inverted_hull(bark_obj, mats["outline"], PARAMS["outline_bark"])
    add_inverted_hull(root_obj, mats["outline"], PARAMS["outline_bark"])
    mesh_objs = mesh.flush()
    for obj in mesh_objs:
        key = obj.data.materials[0].name if obj.data.materials else ""
        if key in ("GT_Leaf", "GT_Leaf2", "GT_Accent"):
            add_inverted_hull(obj, mats["outline"], PARAMS["outline_leaf"])
        elif key == "GT_Moss":
            add_inverted_hull(obj, mats["outline"], PARAMS["outline_moss"])

    # 量尺寸（跳过地面??? 相机灯光 + 渲染/导出
    n_obj = len(bpy.context.scene.objects)
    maxz, span, n_vert = _measure_scene()
    print(f"[game_tree] objects={n_obj} verts={n_vert} "
          f"leaf_tips={len(leaf_points)} deco={deco}")
    print(f"[game_tree] size: h={maxz:.2f}m span={span:.2f}m")

    _render_and_export(mats, mesh, maxz, span, render_path, export_path)

    print(f"[game_tree] done in {time.time() - t0:.1f}s")
    return dict(variant=variant_key, seed=seed, h=round(maxz, 2),
                span=round(span, 2), verts=n_vert, deco=deco)


def build_species(seed, species_key, render_path=None, export_path=None, scale=1.0):
    """按现实树种（SPECIES）生成一棵小树。返回统???dict???
    ???build_tree 的差别：树形???builder 分派（pine/palm 专属，sc 走空间殖民）???    叶片技术由 foliage 分派，cards/scatter 为开放面片不加反壳描边（hull=False）???    """
    global PARAMS
    if species_key in REAL_SPECIES and not PLAIN:
        _cfg = REAL_SPECIES_CFG.get(species_key)
        if _cfg:
            _keep = dict(REAL)
            REAL.update(_cfg)
            try:
                return _build_species_realistic(seed, species_key, render_path,
                                                export_path, scale)
            finally:
                REAL.clear()
                REAL.update(_keep)
        return _build_species_realistic(seed, species_key, render_path,
                                        export_path, scale)
    sp = SPECIES[species_key]
    v = VARIANTS[sp["variant"]]
    p = copy.deepcopy(BASE_PARAMS)
    p.update(v.get("shape", {}))
    form = dict(sp.get("form", {}))
    sc_over = form.pop("sc", None)
    p.update(form)
    if sc_over:
        p["sc"].update(sc_over)
    p = _apply_scale(p, scale)
    PARAMS = p

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[game_tree] species={species_key}({v['label']}) seed={seed}")

    clear_scene()
    mats = build_materials(v)

    bark_curves = CurveBatch("GT_TrunkBranches", PARAMS["trunk_bevel_res"])
    root_curves = CurveBatch("GT_Roots", PARAMS["trunk_bevel_res"])
    mesh = MeshBatch(PARAMS["color_noise_amp"], PARAMS["color_noise_scale"])

    builder = sp["builder"]
    if builder in ("pine", "palm"):
        build_fn = _build_pine if builder == "pine" else _build_palm
        leaf_points = build_fn(rng, mats, mesh, bark_curves)
        make_roots(rng, root_curves)
        segments, z_min = [], 0.0
    else:
        trunk_pts = make_trunk(rng, bark_curves)
        make_roots(rng, root_curves)
        h = PARAMS["trunk_h"]
        sc_origin = trunk_pts[max(1, int(len(trunk_pts) * PARAMS["branch_start"]))]
        canopy_center = trunk_pts[-1] + Vector((0, 0, h * PARAMS["canopy_lift"]))
        canopy_size = (h * PARAMS["canopy_dx"], h * PARAMS["canopy_dy"],
                       h * PARAMS["canopy_dz"])
        # 记录空间殖民输出的曲线段，供 scatter 叶片垂挂
        segments = []
        orig_add = bark_curves.add
        def rec_add(points, radii):
            segments.append([Vector(q) for q in points])
            orig_add(points, radii)
        bark_curves.add = rec_add
        leaf_points = space_colonization(
            rng, sc_origin, canopy_center, canopy_size, bark_curves)
        z_min = canopy_center.z - canopy_size[2] * 0.55

    tips = [q for q in leaf_points if q.z >= z_min] or leaf_points

    if builder == "sc":
        foliage = sp["foliage"]
        if foliage == "sphere":
            _grow_leaves(tips, rng, mats, mesh, v)
            n_leaf = len(tips)
        elif foliage == "faceted":
            n_leaf = _leaves_faceted(tips, rng, mats, mesh, v)
        elif foliage == "cards":
            n_leaf = _leaves_cards(tips, rng, mats, mesh, v)
        else:   # scatter
            n_leaf = _leaves_scatter(segments, tips, rng, mats, mesh, v, z_min)
    else:
        n_leaf = len(leaf_points)

    deco = {}
    if v.get("fruits"):
        deco["fruits"] = add_fruits(tips, rng, mats, mesh, v["fruits"])
    if v.get("crystals"):
        deco["crystals"] = add_crystals(tips, rng, mats, mesh,
                                        v["crystals"], PARAMS["trunk_h"])
    if builder != "palm":       # 棕榈光干，无苔藓
        add_moss(rng, mats, mesh)

    bark_obj = curves_to_mesh(bark_curves.finish(mats["bark"]))
    root_obj = curves_to_mesh(root_curves.finish(mats["root"]))
    _apply_vcol(bark_obj.data, PARAMS["color_noise_amp"],
                PARAMS["color_noise_scale"], off=1.0)
    _apply_vcol(root_obj.data, PARAMS["color_noise_amp"],
                PARAMS["color_noise_scale"], off=2.0)
    add_inverted_hull(bark_obj, mats["outline"], PARAMS["outline_bark"])
    add_inverted_hull(root_obj, mats["outline"], PARAMS["outline_bark"])
    for obj in mesh.flush():
        key = obj.data.materials[0].name if obj.data.materials else ""
        if key in ("GT_Leaf", "GT_Leaf2", "GT_Accent") and sp.get("hull"):
            add_inverted_hull(obj, mats["outline"], PARAMS["outline_leaf"])
        elif key == "GT_Moss":
            add_inverted_hull(obj, mats["outline"], PARAMS["outline_moss"])

    _apply_fit(species_key)
    maxz, span, n_vert = _measure_scene()
    print(f"[game_tree] species={species_key} leaf_units={n_leaf} verts={n_vert} "
          f"h={maxz:.2f}m span={span:.2f}m deco={deco}")

    _render_and_export(mats, mesh, maxz, span, render_path, export_path)

    print(f"[game_tree] done in {time.time() - t0:.1f}s")
    return dict(species=species_key, seed=seed, h=round(maxz, 2),
                span=round(span, 2), verts=n_vert, deco=deco)


# =====================================================================
# 写实管线（oak pilot???# ---------------------------------------------------------------------
# 输出契约与旧路径完全一致（纯顶点色几何：零贴图 / ???UV / 零切???/
# ???billboard / 反壳描边），只把「外???+ 几何构成」换成写实结构并把面数压进预算???#
# 机制 1  焊接 + 平滑着色：曲线产出的本来就是焊接网格（旧代码是把它平面着色导出的），
#         这里按角度阈值平滑着色。阈值必???> 管周向角??? ???60° / 8 ???45°），
#         否则周向边被当硬??????导出顶点翻数倍。取 75°???# 机制 2  独立描边壳：GT_Outline 为单独对象，只包??????根（苔藓不包），宽度 0.017???#         LOD0 保留壳；叶片不用几何壳，改用顶点色「叶缘压暗」替代???# 机制 3  曲线???parent 链合并（同分辨率下面数减半且接缝消失??? 分档分辨率：
#         主枝 res_u=3 / 8 边，细枝 res_u=1 / 6 边；max_iter 60???0、kill_dist 0.40???.34???# 机制 4  真分叉（25°???5°、方向记???0.25??? 卡片叶（6 点泪滴卡片、法线朝天???#         尖朝外并 20°???5° 下垂、叶???137.5°??? 各向异性树皮顶点色 + 树冠内部 AO +
#         基部压暗 + 指数锥度与板???+ 材质桶并???3 个???# =====================================================================

REAL = dict(
    # --- 主干（第 3 轮：断面 64 边、环 196，周???1.5 cm / 环间 1.9 cm 采样???--
    trunk_h=3.7,                                             # 覆盖 oak form ???3.4，对齐原??? 5.24 m
    trunk_points=40, trunk_res_u=5, trunk_bevel_res=30,      # sides=2b+4=64 ???× 196 ???
    trunk_taper=(0.58, 0.75, 0.42),                          # r = bevel*(a*(1-t)^b + c)
    buttress=(0.08, 9.0),                                    # 板根 flare??? A*exp(-t*K)
    lean=(0.0, 5.0), trunk_caps=True,                        # 封端盖（修顶部开口）
    # --- ???---
    root_points=5, root_res_u=2, root_bevel_res=6,           # 16 ???
    root_ratio=(1.40, 0.95, 0.55, 0.26, 0.08),
    root_reach=(3.5, 5.0), root_lift=0.34, root_caps=True,
    # --- ???---
    coarse_depth=6, coarse_res_u=3, coarse_bevel_res=6,      # 16 ???
    fine_res_u=1, fine_bevel_res=2,                          # 8 ???
    fork_depth=7, fork_att_min=2, fork_angle=(25.0, 45.0), fork_memory=0.25,
    depth_limit=24, max_iter=50, kill_dist=0.34,
    # --- 叶（???3 轮：4 点弯曲卡???/ 2 三角，小且多???--
    cards_total=14400, cards_weight=(1.4, 0.7, 4),
    card_len=(0.095, 0.145), card_wid=(0.70, 0.85),
    phyllo=137.5, droop=(16.0, 38.0), leaf_roll=46.0,
    # ???4 轮：叶不再只挂枝???—???cards_vol_frac 的叶量撒在冠体椭球壳层内
    # （vol_r 是「实际冠半径」的倍数区间），随机偏航 + 随机滚转 + 保留下垂
    cards_vol_frac=0.55, vol_r=(0.50, 0.92), vol_z=0.85, vol_droop=(8.0, 42.0),
    twig_nodes=5, twig_len=0.95,
    leaf_edge=0.40, leaf_tip=0.55, leaf_bright=0.10,
    leaf_zgrad=(0.70, 0.30),
    # --- 苔藓（第 2 轮：贴在真实锥度上、半嵌入、数量略减）---
    moss_n=(3, 7), moss_size=(0.028, 0.058), moss_sink=0.42, moss_tint=0.42,
    # --- 描边（第 3 轮：同心低分辨率壳，半径统一 +width???--
    outline_R=0.024,
    branch_r_max=0.085,      # 管道模型饱和上限（枝基不得粗过主干基部的 1/4???
    trunk_shell_bevel_res=6, trunk_shell_res_u=2,            # 16 ???× 78 ???
    root_shell_bevel_res=6, root_shell_res_u=2,              # 16 边（根基半径???0.47 m???
    coarse_shell_bevel_res=3, coarse_shell_res_u=2,          # 10 ???    # --- 顶点???---
    # ???3 轮：主频提到 16.5/m（干周长 0.97 m ??????16 条纵棱），tanh 锐化 5.5???    # z 压缩 0.12 让棱沿高度缓慢摆动（低频定棱位）+ 高频细节叠层???
    bark_freq=(13.0, 34.0, 76.0), bark_amp=0.85, bark_sharp=3.0, bark_plate=0.70,
    bark_ridges=16.0, bark_phase=0.55, bark_phase_z=0.30,   # 周向 16 条纵???+ 沿高度缓慢摆???
    bark_disp=0.006, bark_disp_frac=0.10,                    # 裂纹法线位移上限??? mm / 半径 10%???
    ao_rho=0.55, ao_dens=0.45, ao_floor=0.28, ao_floor_bark=0.46,
    ao_radius=0.55, ao_ref=10.0,
    base_dark=0.25, base_h=0.35,
    smooth_angle=75.0,
)

REAL_SPECIES = ("oak", "cherry", "willow", "pine", "birch", "verdant", "ember", "glowmoon", "amethyst", "blossom")

# 批次 1/批 2：写实管线按树种覆盖叶形/张数/下垂/REAL 级几何参数
REAL_SPECIES_CFG = {
    "oak": dict(vol_z=0.88),
    "cherry": dict(trunk_h=3.28, cards_total=10500, card_len=(0.085, 0.125), vol_z=0.74, card_wid=(0.72, 0.88), droop=(14.0, 40.0), vol_droop=(10.0, 45.0), leaf_zgrad=(0.85, 0.3)),
    "willow": dict(trunk_h=3.375, cards_total=11000, card_len=(0.13, 0.19), card_wid=(0.2, 0.27), droop=(46.0, 80.0), cards_vol_frac=0.58, vol_droop=(50.0, 85.0), vol_r=(0.55, 0.99), twig_len=1.5, leaf_zgrad=(0.75, 0.35)),
    "pine": dict(trunk_h=2.976, cards_total=3450, card_len=(0.1, 0.155), card_wid=(0.1, 0.16), droop=(4.0, 18.0), cards_vol_frac=0.62, vol_droop=(3.0, 16.0), leaf_zgrad=(0.9, 0.2)),
    "birch": dict(trunk_h=3.82, cards_total=13000, card_len=(0.055, 0.085), card_wid=(0.75, 0.9), droop=(20.0, 45.0), vol_droop=(16.0, 48.0), leaf_zgrad=(0.8, 0.4)),
    "verdant": dict(trunk_h=4.3, cards_total=9000, card_len=(0.105, 0.155), card_wid=(0.72, 0.86), droop=(16.0, 40.0), vol_z=0.88, leaf_zgrad=(0.72, 0.32)),
    "ember": dict(trunk_h=3.9, cards_total=8000, card_len=(0.1, 0.15), card_wid=(0.74, 0.88), droop=(14.0, 38.0), vol_z=0.86, leaf_zgrad=(0.74, 0.34)),
    "glowmoon": dict(trunk_h=4.5, cards_total=6500, card_len=(0.095, 0.14), card_wid=(0.62, 0.8), droop=(12.0, 34.0), vol_z=0.86, leaf_zgrad=(0.76, 0.36)),
    "amethyst": dict(trunk_h=5.4, cards_total=14000, card_len=(0.085, 0.13), card_wid=(0.62, 0.8), droop=(10.0, 30.0), vol_z=0.88, leaf_zgrad=(0.8, 0.38)),
    "blossom": dict(trunk_h=3.9, cards_total=14000, card_len=(0.075, 0.115), card_wid=(0.8, 0.95), droop=(18.0, 42.0), vol_z=0.86, leaf_zgrad=(0.8, 0.36)),
}

# =====================================================================
# 设计 v2（冠形分瓣 / 冠底开口 / 露枝 / 板根 / 细叶）
#   lobes    : 冠体由几个椭球瓣拼成（1 = 旧行为：单椭球）
#   spread   : 瓣心相对冠半径的水平铺开比例
#   lr       : 每个副瓣的半径系数（相对主瓣）
#   lz       : 副瓣中心的垂直偏移（相对冠半高，负 = 更低）
#   skirt    : 冠底开口比例（0.3 = 最下面 30% 不铺体积叶，露出主干与主枝）
#   card     : 叶卡长度系数（<1 = 叶更细碎，避免"麦片"感）
# 设计 v2：冠形分瓣 / 冠底开口 / 露枝 / 板根 / 细叶
#   lobes    : 冠体由几个椭球瓣拼成（1 = 旧行为：单椭球）
#   spread   : 瓣心相对冠半径的水平铺开比例
#   lr       : 每个副瓣的半径系数（相对主瓣）
#   lz       : 副瓣中心的垂直偏移（相对冠半高，负 = 更低）
#   skirt    : 冠底开口比例（0.3 = 最下面 30% 不铺体积叶，露出主干与主枝）
#   card     : 叶卡长度系数（<1 = 叶更细碎，避免"麦片"感）
# 设计 v3：主枝出枝位
#   limbs    : 初始主枝数（0 = 全部从同一点出枝，即旧的 wishbone 行为）
#   limb_span: 出枝高度占主干的比例（沿主干分布）
#   limb_tilt: 出枝离轴倾向（越大越水平）
# =====================================================================
DESIGN2 = True
DESIGN2_CFG = {
    "oak": dict(hm=3.238, wm=0.850, lobes=4, spread=0.5, lr=(0.46, 0.66), lz=(-0.16, 0.26), skirt=0.26, cards=1.35, card=0.95, bstart=0.56, iup=0.5, limb_span=0.30, limb_tilt=0.78, limbs=5, nin=5),
    "cherry": dict(hm=2.012, wm=0.850, lobes=5, spread=0.58, lr=(0.4, 0.58), lz=(-0.1, 0.3), skirt=0.24, cards=1.1, card=0.95, limb_span=0.26, limb_tilt=0.66, limbs=5, nin=5),
    "willow": dict(hm=2.574, wm=0.850, lobes=5, spread=0.52, lr=(0.44, 0.62), lz=(-0.34, 0.06), skirt=0.16, cards=1.55, card=0.97, limb_span=0.22, limb_tilt=0.58, limbs=5, nin=5),
    "pine": dict(hm=4.194, wm=0.850, lobes=3, spread=0.3, lr=(0.4, 0.62), lz=(0.12, 0.5), skirt=0, cards=2.6, card=1, cardl=1.7, cdz=1.15),
    "birch": dict(hm=2.732, wm=0.850, lobes=3, spread=0.4, lr=(0.4, 0.55), lz=(0.06, 0.4), skirt=0.1, cards=1.55, card=0.95, cdz=1.7, clift=0.4, limb_span=0.3, limb_tilt=0.7, limbs=4, nin=4),
    "verdant": dict(hm=2.093, wm=0.850, lobes=4, spread=0.52, lr=(0.46, 0.66), lz=(-0.14, 0.26), skirt=0.24, cards=1.5, card=0.95, limb_span=0.26, limb_tilt=0.64, limbs=5, nin=5),
    "ember": dict(hm=1.890, wm=0.850, lobes=4, spread=0.52, lr=(0.44, 0.62), lz=(-0.12, 0.26), skirt=0.24, cards=1.1, card=0.95, limb_span=0.26, limb_tilt=0.64, limbs=5, nin=5),
    "glowmoon": dict(hm=1.876, wm=0.850, lobes=3, spread=0.48, lr=(0.44, 0.62), lz=(-0.12, 0.24), skirt=0.22, cards=1.45, card=0.96, limb_span=0.24, limb_tilt=0.62, limbs=4, nin=4),
    "amethyst": dict(hm=1.847, wm=0.850, lobes=4, spread=0.5, lr=(0.42, 0.6), lz=(-0.1, 0.28), skirt=0.2, cards=1.55, card=0.95, limb_span=0.24, limb_tilt=0.6, limbs=5, nin=5),
    "blossom": dict(hm=1.673, wm=0.850, lobes=5, spread=0.56, lr=(0.4, 0.58), lz=(-0.08, 0.28), skirt=0.24, cards=1, card=0.95, limb_span=0.26, limb_tilt=0.66, limbs=5, nin=5),
}

_D2_SAVED = None
_D2_SCALE = []


def _d2_begin(species_key):
    """按树种改写 REAL 的几何常量；返回上一轮的快照用于收尾还原。"""
    global _D2_SAVED
    if _D2_SAVED is not None:
        REAL.update(_D2_SAVED)
        _D2_SAVED = None
    d = DESIGN2_CFG.get(species_key) if DESIGN2 else None
    if not d:
        return None
    _D2_SAVED = dict(REAL)
    REAL["card_len"] = tuple(x * d.get("cardl", d.get("card", 1.0))
                             for x in _D2_SAVED["card_len"])
    REAL["card_wid"] = tuple(min(1.0, x * d.get("cardw", 1.0))
                             for x in _D2_SAVED["card_wid"])
    REAL["cards_total"] = int(_D2_SAVED["cards_total"] * d.get("cards", 1.0))
    REAL["twig_len"] = _D2_SAVED["twig_len"] * d.get("twig", 0.45)
    REAL["cards_vol_frac"] = min(0.82, _D2_SAVED["cards_vol_frac"] + d.get("vol", 0.08))
    REAL["root_reach"] = tuple(d.get("reach", (3.2, 4.2)))
    REAL["root_ratio"] = tuple(d.get("ratio", (1.45, 1.05, 0.62, 0.26, 0.05)))
    REAL["trunk_taper"] = tuple(d.get("taper", (0.62, 0.80, 0.28)))
    REAL["vol_r"] = tuple(d.get("volr", (0.30, 0.95)))
    # real-scale: hm scales the trunk (whole tree grows), wm scales crown only (to narrow W/H)
    hm = float(d.get("hm", 1.0))
    wm = float(d.get("wm", 1.0))
    if hm != 1.0:
        # 只放大主干高度会把枝干生成参数（sc.influence_dist/step/leaf_r…）留在原尺度，
        # 冠就散成"一根杆 + 远处一团碎叶"。必须按 _apply_scale 的口径整组放大。
        def _base(k):
            if k in _D2_SAVED:
                return _D2_SAVED[k]
            return BASE_PARAMS[k]
        _hm_dia = hm ** 0.75          # allometry: height x3 -> trunk diameter about x2.3
        REAL["trunk_h"] = _base("trunk_h") * hm
        for _k in ("trunk_bevel", "root_bevel"):
            REAL[_k] = _base(_k) * _hm_dia
        REAL["amp"] = tuple(x * hm for x in _base("amp"))
        REAL["leaf_r"] = tuple(x * hm for x in _base("leaf_r"))
        _sc = dict(REAL.get("sc") or BASE_PARAMS["sc"])
        for _k in ("influence_dist", "kill_dist", "step", "leaf_radius", "root_radius"):
            if _k in _sc:
                _sc[_k] = _sc[_k] * hm
        REAL["sc"] = _sc
        REAL["root_reach"] = tuple(x * min(hm, 1.35) for x in REAL["root_reach"])
        # 叶卡跟着放大，否则大树的叶子还是原来的米粒大小（整株只有枝、没有冠）
        # 叶片尺寸不随树高同比放大（真实叶片大小与树高无关）：
        # 直接 x hm 会让 17 m 的樱桃叶变成 1 m 的大纸片，贴脸看是灾难。
        _cs = 1.0  # 实测：卡按 hm 放大在 30 m 外才有实体感；夹紧会让中景树"掉光叶子"
        REAL["card_len"] = tuple(x * hm * _cs for x in REAL["card_len"])
        REAL["card_wid"] = tuple(min(1.0, x * hm * _cs) for x in REAL["card_wid"])
        REAL["twig_len"] = REAL["twig_len"] * hm * _cs
        # 卡数不涨反而要减：卡已按 hm 放大（面积 x hm^2），大树在同样卡数下更满；
        # 实测 12.0 M primitives / 72 fps，砍到 0.72 换回帧率，视觉上用更小的卡补密度
        REAL["cards_total"] = max(1200, int(REAL["cards_total"] * 0.72))
        # 分支管分辨率降一档（管数/段数按尺度涨，三角会炸到 25 万）
        REAL["fine_res_u"] = 1
        REAL["coarse_res_u"] = max(2, int(_base("coarse_res_u")) - 1)
    _D2_SCALE.append((hm, wm, float(d.get("dzm", 1.0))))
    return d


def _d2_end():
    global _D2_SAVED
    if _D2_SAVED is not None:
        REAL.update(_D2_SAVED)
        _D2_SAVED = None


def _make_lobes(rng, center, size, cfg):
    """冠体分瓣：主瓣 + n-1 个副瓣（绕主瓣水平铺开、高低错落）。"""
    lobes = [(center.copy(), size)]
    n = int(cfg.get("lobes", 1)) if cfg else 1
    if n <= 1:
        return lobes
    rx, ry, rz = size
    sp = float(cfg.get("spread", 0.6))
    for k in range(n - 1):
        ang = 2.0 * math.pi * k / (n - 1) + rng.uniform(-0.45, 0.45)
        f = rng.uniform(0.58, 1.0) * sp
        oz = rng.uniform(*cfg.get("lz", (0.0, 0.2))) * rz
        lr = rng.uniform(*cfg.get("lr", (0.45, 0.65)))
        lobes.append((center + Vector((math.cos(ang) * rx * f,
                                       math.sin(ang) * ry * f, oz)),
                      (rx * lr, ry * lr, rz * lr)))
    return lobes


def _lobe_cover(p, lobes):
    """点到分瓣并集的归一化距离：<1 在瓣内，=1 在瓣面，>1 在瓣外。"""
    best = 1e9
    for c, r in lobes:
        d = ((p.x - c.x) / max(r[0], 1e-6)) ** 2 + \
            ((p.y - c.y) / max(r[1], 1e-6)) ** 2 + \
            ((p.z - c.z) / max(r[2], 1e-6)) ** 2
        if d < best:
            best = d
    return math.sqrt(best)


def _sample_lobe_r(rng, lobes):
    """在分瓣并集里取一个吸引子（每瓣等概率，瓣内均匀）。"""
    c, r = lobes[rng.randrange(len(lobes))]
    return _sample_ellipsoid_r(rng, c, r[0], r[1], r[2])



PLAIN = False

def _bsdf_rgb(mat):
    """取材???Principled BSDF ???Base Color（已???boost_color 后的线性值）???"""
    c = mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value
    return (float(c[0]), float(c[1]), float(c[2]))


def _bucket_mat(name, rgb, rough, cull=True):
    """材质桶材质：Base Color = 桶内最强本色，顶点色乘子承载部件本色比???
    cull=False 用于树叶桶：卡片是单面几何，关掉背面剔除才不会从树下看穿
    （glTF 导出???doubleSided=true??? 字节几何代价，只多一份填充率）???    """
    m = make_mat(name, (0.5, 0.5, 0.5), rough=rough)
    m.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (
        rgb[0], rgb[1], rgb[2], 1.0)
    m.use_backface_culling = cull
    _add_vcol_mul(m)
    return m


class RealBatch:
    """材质桶批次：把多个部件压进同一???mesh（单材质），逐顶点记 part ???mul???
    add() 的签名与 MeshBatch.add 兼容（第一参数 mat 被忽略）???    因此 add_sphere / add_icosphere / add_moss 这些旧函数可以原样复用???    """

    def __init__(self, name):
        self.name = name
        self.verts = []
        self.faces = []
        self.parts = []
        self.muls = []
        self.tag = "bark"
        self._one = (1.0, 1.0, 1.0)

    def add(self, mat, verts, faces, loc=(0.0, 0.0, 0.0),
            scale=(1.0, 1.0, 1.0), rz=0.0, muls=None):
        off = len(self.verts)
        c, s = math.cos(rz), math.sin(rz)
        for i, v in enumerate(verts):
            x = v[0] * scale[0]
            y = v[1] * scale[1]
            z = v[2] * scale[2]
            if rz:
                x, y = x * c - y * s, x * s + y * c
            self.verts.append((x + loc[0], y + loc[1], z + loc[2]))
            self.parts.append(self.tag)
            self.muls.append(muls[i] if muls else self._one)
        for f in faces:
            self.faces.append(tuple(i + off for i in f))


class CurveBatchR(CurveBatch):
    """CurveBatch + ???spline 分辨???+ 可选封端盖???
    面数公式（已实测标定）：quads = spans × res_u × (2*bevel_res + 4)???    spans = 控制点数 - 1；顶点数 = (spans*res_u + 1) × (2*bevel_res + 4)???    caps=True 时给开口样条两端补 n-gon 端盖（旧管线从未设置 use_fill_caps???    导致树干顶端是一个能看进管内的开口——第 2 轮缺???2）???    """

    def __init__(self, name, bevel_res, res_u, caps=False):
        CurveBatch.__init__(self, name, bevel_res)
        self.res_u = max(1, int(res_u))
        self.caps = bool(caps)

    def finish(self, mat):
        obj = CurveBatch.finish(self, mat)
        obj.data.resolution_u = self.res_u
        obj.data.use_fill_caps = self.caps
        for sp in obj.data.splines:
            sp.resolution_u = self.res_u
        return obj


def _bake_mesh_into(obj, batch, tag):
    """???mesh 对象的全部顶???面按世界坐标并入 RealBatch???"""
    mw = obj.matrix_world
    me = obj.data
    off = len(batch.verts)
    for v in me.vertices:
        p = mw @ v.co
        batch.verts.append((p.x, p.y, p.z))
        batch.parts.append(tag)
        batch.muls.append((1.0, 1.0, 1.0))
    for poly in me.polygons:
        batch.faces.append(tuple(i + off for i in poly.vertices))


def _mk_obj(name, verts, faces, mat):
    """from_pydata 建对象并校验（validate 若丢面会打印告警）???"""
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    n_before = len(mesh.polygons)
    mesh.validate(verbose=False)
    if len(mesh.polygons) != n_before:
        print(f"[game_tree] WARN {name}: validate dropped "
              f"{n_before - len(mesh.polygons)} faces")
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def _shade_smooth(obj, angle_deg):
    """按角度阈值平滑着色：管周向边???5°/60°）保持平滑，真折角保持硬边???"""
    me = obj.data
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.normal_update()
    thr = math.radians(angle_deg)
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2:
            if e.calc_face_angle(0.0) > thr:
                e.smooth = False
        else:
            e.smooth = False
    bm.to_mesh(me)
    bm.free()
    me.update()


def _twist_r(t, phase, amps):
    """???_twist 的写实版：不???×t（基部零位移改由调用方减???t=0 值实现）???"""
    return (math.sin(t * math.pi * 1.3 + phase[0]) * amps[0]
            + math.sin(t * math.pi * 2.7 + phase[1]) * amps[1]
            + math.sin(t * math.pi * 4.8 + phase[2]) * amps[2])


def make_trunk_r(rng, curves):
    """主干：指数锥???+ 板根 flare + 平滑倾斜 + 多控制点曲率???"""
    R = REAL
    h = PARAMS["trunk_h"]
    bevel = PARAMS["trunk_bevel"]
    amps = PARAMS["amp"]
    px = [rng.uniform(0.0, 6.283) for _ in range(3)]
    py = [rng.uniform(0.0, 6.283) for _ in range(3)]
    lean_a = rng.uniform(0.0, 6.283)
    lean = math.radians(rng.uniform(*R["lean"]))
    x0 = _twist_r(0.0, px, amps)
    y0 = _twist_r(0.0, py, amps)
    a, b, c = R["trunk_taper"]
    A, K = R["buttress"]
    pts, radii = [], []
    n = R["trunk_points"]
    for i in range(n):
        t = i / float(n - 1)
        x = _twist_r(t, px, amps) - x0 + math.cos(lean_a) * lean * h * t
        y = _twist_r(t, py, amps) - y0 + math.sin(lean_a) * lean * h * t
        pts.append(Vector((x, y, h * t)))
        radii.append(bevel * (a * (1.0 - t) ** b + c + A * math.exp(-t * K)))
    curves.add(pts, radii)
    return pts, radii


def _trunk_radius_at(t):
    """给定归一化高???t 的主干半径（???make_trunk_r 同一公式，供苔藓/位移植用）???"""
    a, b, c = REAL["trunk_taper"]
    A, K = REAL["buttress"]
    return PARAMS["trunk_bevel"] * (a * (1.0 - t) ** b + c + A * math.exp(-t * K))


def add_moss_r(rng, mats, batch):
    """苔藓（写实版）：贴在真实锥度面上、半嵌入、本色乘子压暗，避免浮空亮绿斑块???
    ???add_moss ???`trunk_bevel*(1.15-0.62*t)` 估算半径，与写实锥度???3~8 mm???    苔藓球因此半个浮在树干外（第 2 轮缺???3 的主要来源）???    """
    R = REAL
    n = rng.randint(*R["moss_n"])
    h = PARAMS["trunk_h"]
    tint = R["moss_tint"]
    batch.tag = "moss"
    one0 = batch._one
    batch._one = (tint, tint * 1.12, tint)
    for _ in range(n):
        t = rng.uniform(0.02, 0.22)
        r = _trunk_radius_at(t) * rng.uniform(0.94, 1.02)
        a = rng.gauss(1.5 * math.pi, 0.9)
        size = rng.uniform(*R["moss_size"])
        # 中心压到面内 moss_sink×size，只露出顶部薄薄一???
        rr = r - size * R["moss_sink"]
        loc = (math.cos(a) * rr, math.sin(a) * rr, h * t)
        add_sphere(batch, mats["moss"], loc, (size, size * 0.42, size),
                   lat=4, lon=6)
    batch._one = one0
    batch.tag = "bark"


def make_roots_r(rng, curves):
    """板根??? 控制点，从干基向外弧线落地并在切向摆动，根部明显加粗???
    返回 (rad_pts, tubes)：rad_pts 供树皮位移植查询半径；tubes 是每条根???    (pts, radii)，同心描边壳要用同一中心线重发一遍（半径 +width）???    """
    R = REAL
    n = max(3, PARAMS["n_roots"])
    bevel = PARAMS["root_bevel"]
    r_base = PARAMS["trunk_bevel"]
    np_ = R["root_points"]
    out = []
    tubes = []
    for k in range(n):
        ang = 2.0 * math.pi * k / n + rng.uniform(-0.28, 0.28)
        ux, uy = math.cos(ang), math.sin(ang)
        reach = r_base * rng.uniform(*R["root_reach"])
        sway = rng.uniform(-1.0, 1.0)
        pts = []
        for j in range(np_):
            t = j / float(np_ - 1)
            rr = r_base * 0.85 + (reach - r_base * 0.85) * (t ** 0.85)
            z = R["root_lift"] * (1.0 - t) ** 1.6
            s = math.sin(t * 2.6 + k) * 0.16 * reach * t * sway
            pts.append(Vector((ux * rr - uy * s, uy * rr + ux * s, z)))
        radii = [bevel * q for q in R["root_ratio"]]
        curves.add(pts, radii)
        tubes.append((pts, radii))
        out.extend(zip(pts, radii))
    return out, tubes


def _sample_ellipsoid_r(rng, center, rx, ry, rz):
    while True:
        x = rng.uniform(-1.0, 1.0)
        y = rng.uniform(-1.0, 1.0)
        z = rng.uniform(-1.0, 1.0)
        if x * x + y * y + z * z <= 1.0:
            return center + Vector((x * rx, y * ry, z * rz))


def _fork_dirs(rng, axis, near, center):
    """真分叉：沿吸引子展布最大的正交方向张开，夹角严格落???25°???5°???"""
    tmp = Vector((0.0, 0.0, 1.0)) if abs(axis.z) < 0.9 else Vector((1.0, 0.0, 0.0))
    e1 = axis.cross(tmp).normalized()
    e2 = axis.cross(e1).normalized()
    s1 = sum(((p - center).dot(e1)) ** 2 for p in near)
    s2 = sum(((p - center).dot(e2)) ** 2 for p in near)
    open_axis = e1 if s1 >= s2 else e2
    half = math.radians(rng.uniform(*REAL["fork_angle"])) * 0.5
    d1 = (axis * math.cos(half) + open_axis * math.sin(half)).normalized()
    d2 = (axis * math.cos(half) - open_axis * math.sin(half)).normalized()
    return [d1, d2]


def space_colonization_r(rng, origin, canopy_center, canopy_size, lobes=None,
                         limbs=None):
    """写实空间殖民：真分叉 + 方向记忆 0.25 + 逐节点半径???
    返回 (nodes, tips)；tips = [(pos, dir, depth), ...]（无子节点的末端）???    """
    R = REAL
    cfg = PARAMS["sc"]
    rx, ry, rz = canopy_size
    atts = []
    guard = cfg["n_attractors"] * 20 + 64
    while len(atts) < cfg["n_attractors"] and guard > 0:
        guard -= 1
        a = (_sample_ellipsoid_r(rng, canopy_center, rx, ry, rz) if not lobes
             else _sample_lobe_r(rng, lobes))
        if math.hypot(a.x, a.y) >= 0.50:
            atts.append(a)
    if atts and min((a - origin).length for a in atts) > cfg["influence_dist"] * 0.8:
        for k in range(8):
            ang = 2.0 * math.pi * k / 8.0
            atts.append(origin + Vector((math.cos(ang) * 0.9,
                                         math.sin(ang) * 0.9, 0.7)))
    nodes = []
    for k in range(cfg["n_initial"]):
        if limbs:
            bp, out, br = limbs[k % len(limbs)]
            d = (out * cfg.get("limb_tilt", 0.65)
                 + Vector((0.0, 0.0, cfg["initial_up"]))).normalized()
            nodes.append({"pos": bp + d * cfg["step"] * 0.5, "dir": d,
                          "parent": None, "children": [], "depth": 0,
                          "base": bp.copy(), "base_r": br})
            continue
        ang = 2.0 * math.pi * k / cfg["n_initial"] + rng.uniform(-0.35, 0.35)
        d = Vector((math.cos(ang), math.sin(ang), cfg["initial_up"])).normalized()
        nodes.append({"pos": origin.copy(), "dir": d, "parent": None,
                      "children": [], "depth": 0})
    for _ in range(R["max_iter"]):
        if not atts:
            break
        taken = {}
        for a in atts:
            best, bd = None, cfg["influence_dist"]
            for nd in nodes:
                d = (a - nd["pos"]).length
                if d < bd:
                    bd, best = d, nd
            if best is not None:
                taken.setdefault(id(best), []).append(a)
        fresh = []
        for nd in nodes:
            near = taken.get(id(nd), ())
            if not near or nd["depth"] >= R["depth_limit"]:
                continue
            avg = Vector((0.0, 0.0, 0.0))
            for a in near:
                avg += (a - nd["pos"]).normalized()
            if avg.length < 1e-6:
                continue
            avg.normalize()
            avg = (avg + Vector((0.0, 0.0, cfg["up_bias"]))).normalized()
            avg = (avg * (1.0 - R["fork_memory"])
                   + nd["dir"] * R["fork_memory"]).normalized()
            dirs = [avg]
            if (len(near) >= R["fork_att_min"] and nd["depth"] >= R["fork_depth"]
                    and not nd["children"]):
                dirs = _fork_dirs(rng, avg, near, nd["pos"])
            for d in dirs:
                pos = nd["pos"] + d * cfg["step"]
                pos = pos + Vector((0.0, 0.0,
                                    -cfg["gravity"] * (pos - origin).length * 0.02))
                nn = {"pos": pos, "dir": d, "parent": nd, "children": [],
                      "depth": nd["depth"] + 1}
                nd["children"].append(nn)
                fresh.append(nn)
        if not fresh:
            break
        nodes.extend(fresh)
        atts = [a for a in atts
                if all((a - n["pos"]).length >= R["kill_dist"] for n in fresh)]
    for nd in sorted(nodes, key=lambda q: -q["depth"]):
        if not nd["children"]:
            nd["radius"] = cfg["leaf_radius"]
        else:
            s2 = sum(ch["radius"] ** 2 for ch in nd["children"])
            nd["radius"] = math.sqrt(s2) * cfg["radius_fat"]
    # 管道模型饱和（第 3 轮）：纯 sqrt(Σ子半径?? 在枝基会累积???0.47 m（比主干
    # 还粗，在主干旁鼓出一???硬腰"——父代理在第 2 轮图上看到的台阶就是这个）???    # ???tanh 平滑饱和???branch_r_max：细枝几乎不变（0.022 ???0.0216），枝基???    # 限到 0.085 m，壳???10 边多边形也才包得住（余量 = 0.019 m > 0）???
    cap = R["branch_r_max"]
    for nd in nodes:
        nd["radius"] = cap * math.tanh(nd["radius"] / cap)
    def _twig(nd):
        """从末端节点回溯出末端小枝折线（基→梢），用于沿枝布叶???
        最多回???twig_nodes 段、总长不超???twig_len，且不越过枝基（parent ???None）???        """
        pts = [nd["pos"]]
        cur, acc = nd, 0.0
        while len(pts) <= REAL["twig_nodes"] and cur["parent"] is not None:
            prev = cur["parent"]
            if prev["parent"] is None:
                break
            acc += (cur["pos"] - prev["pos"]).length
            pts.append(prev["pos"])
            cur = prev
            if acc >= REAL["twig_len"]:
                break
        pts.reverse()
        return pts

    tips = [(nd["pos"], nd["dir"], nd["depth"], _twig(nd)) for nd in nodes
            if not nd["children"] and nd["depth"] > 0]
    return nodes, tips


def _collect_chains(nodes, split_depth):
    """???node 树切成「单子链」，再按 depth 档位拆成 coarse/fine 段???
    返回 [(kind, [node, ...]), ...]；换档处共享关节节点，避免断口???    """
    starts = [nd for nd in nodes
              if nd["parent"] is None or len(nd["parent"]["children"]) != 1]
    out = []
    for st in starts:
        seq, cur = [], st
        while True:
            seq.append(cur)
            if len(cur["children"]) == 1:
                cur = cur["children"][0]
            else:
                break

        def kind_of(nd):
            return "coarse" if nd["depth"] < split_depth else "fine"

        kind, seg = kind_of(seq[0]), [seq[0]]
        for k in range(1, len(seq)):
            kk = kind_of(seq[k])
            if kk != kind:
                out.append((kind, seg))
                seg, kind = [seq[k - 1], seq[k]], kk
            else:
                seg.append(seq[k])
        out.append((kind, seg))
    return out


def _emit_chains(chains, origin, root_radius, coarse_batch, fine_batch,
                 shell_raw=None):
    """??????连续 spline：同一条链一次成型（旧路径是每节点一条独???spline）???
    shell_raw 给定时，粗枝链的 (pts, radii) 会被收集起来，供同心壳以低分辨率
    重发一遍（细枝不发壳—??? cm 的枝???17 mm 黑边会糊成一团）???    """
    n_spl = 0
    for kind, seg in chains:
        batch = coarse_batch if kind == "coarse" else fine_batch
        pts = [nd["pos"] for nd in seg]
        rad = [nd["radius"] for nd in seg]
        par = seg[0]["parent"]
        if par is not None:
            pts, rad = [par["pos"]] + pts, [par["radius"]] + rad
        elif seg[0].get("base") is not None:
            _bp = seg[0]["base"]
            _br = seg[0].get("base_r") or root_radius
            pts, rad = [_bp] + pts, [_br] + rad
        else:
            pts, rad = [origin] + pts, [root_radius] + rad
        batch.add(pts, rad)
        if shell_raw is not None and kind == "coarse":
            # 丢掉粗枝壳的???1 个点：那一段在主干内部，壳会贴着主干侧壁露出一???            # 大黑领（v3 首版 1.5 m 特写实测）。从枝出干处起步即可???
            if len(pts) > 3:
                shell_raw.append((pts[1:], rad[1:]))
        n_spl += 1
    return n_spl


def _make_ao_ctx(points, center, size):
    """树冠内部 AO 上下文：外包椭球 + 叶点占据网格???"""
    cell = max(0.25, REAL["ao_radius"])
    cells = {}
    for p in points:
        k = (int(math.floor(p.x / cell)), int(math.floor(p.y / cell)),
             int(math.floor(p.z / cell)))
        cells.setdefault(k, []).append(p)
    return {"center": center, "r": size, "cells": cells, "cell": cell,
            "radius": REAL["ao_radius"], "ref": REAL["ao_ref"]}


def _ao_factor(co, ctx, fl=None):
    """遮蔽 = clamp(1 - (0.55·ρ + 0.45·density), 0.28, 1)???
    density ???C1 连续???w=(1-d²/r²)² 求和；旧版是硬阈值计数，会在网格边界
    留下一条横向色带（oak 干上实测可见），核化后消除。树皮另抬高下限???    """
    c = ctx["center"]
    rx, ry, rz = ctx["r"]
    dx = (co.x - c.x) / rx
    dy = (co.y - c.y) / ry
    dz = (co.z - c.z) / rz
    rho = 1.0 - math.sqrt(dx * dx + dy * dy + dz * dz)
    rho = 0.0 if rho < 0.0 else (1.0 if rho > 1.0 else rho)
    cell, rad = ctx["cell"], ctx["radius"]
    cx = int(math.floor(co.x / cell))
    cy = int(math.floor(co.y / cell))
    cz = int(math.floor(co.z / cell))
    r2 = rad * rad
    w = 0.0
    for a in (-1, 0, 1):
        for b in (-1, 0, 1):
            for d in (-1, 0, 1):
                for p in ctx["cells"].get((cx + a, cy + b, cz + d), ()):
                    d2 = (p - co).length_squared
                    if d2 <= r2:
                        t = 1.0 - d2 / r2
                        w += t * t
    dens = w / ctx["ref"]
    dens = 1.0 if dens > 1.0 else dens
    v = 1.0 - (REAL["ao_rho"] * rho + REAL["ao_dens"] * dens)
    f = REAL["ao_floor"] if fl is None else fl
    return f if v < f else v


def _bark_terms(co):
    """树皮噪声三项：角向棱场（主） + 高频粗糙细节???
    ???3 轮最终方案（前几版用各向异???FBM + tanh，实测只能得???2~4 块大斑，
    `crack_probe.py` ???z∈[1.4,1.8] 环上量到极差 6.09x 但只???8 条纵棱）???    现在按父代理指定的「沿周向的角向频???+ 沿高度缓慢变化」构造：
        a  = atan2(y, x)                            周向???        ph = bark_phase * 低频噪声(z)               相位沿高度缓慢摆??????棱不笔直
        s  = sin(bark_ridges * a + ph)              ???沟位置（bark_ridges 条纵棱）
        plate = tanh(bark_sharp * s)                方波化：宽板???+ 窄深???    细枝（r 小）上棱场同样成立，只是细节项被 ao/半径位移上限压住???    """
    F = REAL["bark_freq"]
    a = math.atan2(co.y, co.x)
    ph = REAL["bark_phase"] * _vnoise3(0.0, 0.0, co.z * REAL["bark_phase_z"], 3)
    N = REAL["bark_ridges"]
    # 双分量：主棱 N 条强???0.84 + 低频 0.45N 条强???0.16（只做板块宽窄扰动，
    # 不再让相邻棱在高度上交叉 —???0.28/相摆 2.2 会织出人字纹，父代理???4 轮否决）
    s = 0.84 * math.sin(N * a + ph) + 0.16 * math.sin(0.45 * N * a + 1.7 * ph)
    plate = math.tanh(REAL["bark_sharp"] * s)
    n2 = _vnoise3(co.x * F[1], co.y * F[1], co.z * F[1] * 0.20, 1)
    n3 = _vnoise3(co.x * F[2], co.y * F[2], co.z * F[2] * 0.26, 2)
    return plate, s, n2, n3


def _bark_crack(co):
    """裂纹???crack ???≈[-1,1]，均值≈0：负???裂隙（暗），正???板块（亮）???"""
    plate, n1, n2, n3 = _bark_terms(co)
    k = REAL["bark_plate"]
    return k * plate + (1.0 - k) * (0.60 * n2 + 0.40 * n3)


def _bark_disp(co, r_local):
    """裂纹法线位移量（米，负???向内推成沟）???
    幅度双重上限：绝???bark_disp，以及局部半径的 bark_disp_frac ???    ——细枝不会被推出锯齿，剪影不变（???2 轮要求）???    """
    plate, _n1, _n2, _n3 = _bark_terms(co)
    amp = min(REAL["bark_disp"], REAL["bark_disp_frac"] * r_local)
    return -amp * max(0.0, -plate)


def _displace_body(obj, batch, rad_pts):
    """按裂纹场沿顶点法线位移本体（??????根），苔藓与叶片不动???
    返回 (moved, max_grad)：max_grad = 沿网格边的位移梯度最大值。位移在切向
    的梯度必???< 1 才不会把相邻顶点翻面（自交）??? 0.9 视为危险???    """
    from mathutils import kdtree
    kd = kdtree.KDTree(len(rad_pts))
    for i, (p, r) in enumerate(rad_pts):
        kd.insert(p, i)
    kd.balance()
    me = obj.data
    nrm = [v.normal.copy() for v in me.vertices]
    co0 = [v.co.copy() for v in me.vertices]
    dsp = [0.0] * len(co0)
    moved = 0
    for i, v in enumerate(me.vertices):
        if batch.parts[i] not in ("bark", "root"):
            continue
        _p, idx, _d = kd.find(co0[i])
        d = _bark_disp(co0[i], rad_pts[idx][1])
        dsp[i] = d
        if d != 0.0:
            v.co = co0[i] + nrm[i] * d
            moved += 1
    me.update()
    max_grad = 0.0
    for e in me.edges:
        a, b = e.vertices[0], e.vertices[1]
        ln = (co0[a] - co0[b]).length
        if ln > 1e-9:
            g = abs(dsp[a] - dsp[b]) / ln
            if g > max_grad:
                max_grad = g
    return moved, max_grad


def _shade_body(part, co, ctx):
    """???根明暗：各向异性纵向裂???× 树冠 AO × 基部压暗???"""
    if part not in ("bark", "root", "twig"):
        return 0.85 if part == "moss" else 1.0
    s = 1.0 + REAL["bark_amp"] * _bark_crack(co)
    s *= 1.0 - REAL["base_dark"] * math.exp(-co.z / REAL["base_h"])
    return s * _ao_factor(co, ctx, REAL["ao_floor_bark"])


def _write_vcol_real(obj, batch, part_rgb, bucket_rgb, shade):
    """Col = gcd(部件本色??? × mul × 明暗。mul 承载卡片本色与边缘压暗???"""
    me = obj.data
    ca = me.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
    for i in range(len(me.vertices)):
        part = batch.parts[i]
        t = part_rgb.get(part, bucket_rgb)
        m = batch.muls[i]
        s = shade(part, me.vertices[i].co)
        ca.data[i].color = (t[0] / bucket_rgb[0] * m[0] * s,
                            t[1] / bucket_rgb[1] * m[1] * s,
                            t[2] / bucket_rgb[2] * m[2] * s, 1.0)


"""写实叶片卡片（第 3 轮：4 顶点 / 2 三角的弯曲菱形叶片）???
局部坐???(lx=沿叶??? ly=叶宽, lz=沿法??????  · 基部收成一点（叶柄），最宽在 42% 处（±0.52），叶尖收拢???0???  · 叶尖沿法线垂 -0.20L、最宽处 -0.05L ???沿长度方向的拱形 + 下垂，不是平板；
  · 4 顶点 / 2 三角 ???同面数预算下卡片数翻倍（7,200???4,400 张）???    叶片单叶???7.5~12.5 cm??? m 处读成「成层小叶」而不是「大盘子」???"""
_CARD_R = [
    (0.00, 0.00, 0.00),      # 0 基（叶柄???
    (0.42, 0.52, -0.05),     # 1 侧（最宽）
    (0.42, -0.52, -0.05),    # 2 侧（最宽）
    (1.00, 0.00, -0.20),     # 3 尖（收拢 + 下垂???
]
_CARD_FACE_R = [(0, 1, 3), (0, 3, 2)]


def _roll_about(ax, ref, ang):
    """???ref 绕单位轴 ax 旋转 ang（Rodrigues），用于叶片随机滚转???"""
    c, s = math.cos(ang), math.sin(ang)
    return (ref * c + ax.cross(ref) * s
            + ax * (ax.dot(ref)) * (1.0 - c)).normalized()


def _leaf_card_wv(base, ax, wd, nrm, ln, wr):
    wv = []
    for (lx, ly, lz) in _CARD_R:
        p = base + ax * (lx * ln) + wd * (ly * ln * wr) + nrm * (lz * ln)
        wv.append((p.x, p.y, p.z))
    return wv


def _leaves_cards_r(rng, rng_fx, mats, batch, tips, v, ao_ctx, canopy_center, fb,
                    lobes=None, design=None):
    """卡片叶：枝梢叶序螺旋 + 冠体壳层体积散布（第 4 轮）???
    ???3 轮的叶只挂在末端小枝上，10 m 视图读成「每根枝挂一排尖刺」的瓶刷???    （父代理???4 轮否决）。现在按 cards_vol_frac 把预算拆成两路：
      1) 枝梢叶：沿末端小枝弧???+ 137.5° 叶序，绕小枝方向排；
      2) 体积叶：在实际冠椭球半径???vol_r 壳层内均匀撒点，每叶独立随???         偏航 + 随机滚转（不再统一朝天/朝下），保留 vol_droop 下垂???    两路共用同一套卡片几何、材质抽签与 AO/高度着色???    """
    R = REAL
    n = len(tips)
    if n == 0:
        return 0
    w_main, w_sec, main_depth = R["cards_weight"]
    wts = [(w_main if t[2] <= main_depth else w_sec) for t in tips]
    tot = sum(wts) or 1.0
    acc, made = 0.0, 0
    up = Vector((0.0, 0.0, 1.0))
    zs = [t[0].z for t in tips]
    z_lo, z_hi = min(zs), max(zs)
    g0, g1 = R["leaf_zgrad"]
    face_fwd = _CARD_FACE_R
    face_rev = [tuple(reversed(f)) for f in face_fwd]
    f0 = face_fwd[0]
    batch.tag = "leaf"

    def zfac(p):
        zf = (p.z - z_lo) / (z_hi - z_lo) if z_hi > z_lo else 0.5
        zf = 0.0 if zf < 0.0 else (1.0 if zf > 1.0 else zf)
        return g0 + g1 * zf

    def emit(base, ax, nrm, ln, wr, sh):
        wd = ax.cross(nrm).normalized()
        wv = _leaf_card_wv(base, ax, wd, nrm, ln, wr)
        e1 = Vector(wv[f0[1]]) - Vector(wv[f0[0]])
        e2 = Vector(wv[f0[2]]) - Vector(wv[f0[0]])
        faces = face_fwd if e1.cross(e2).z >= 0.0 else face_rev
        col = _bsdf_rgb(_pick_leaf_mat(rng_fx, mats, v))
        muls = []
        for q in range(len(wv)):
            e = (1.0 if q == 0 else
                 (R["leaf_edge"] if q in (1, 2) else R["leaf_tip"]))
            muls.append((col[0] / fb[0] * e * sh, col[1] / fb[1] * e * sh,
                         col[2] / fb[2] * e * sh))
        batch.add(None, wv, faces, muls=muls)

    # ---- 1) 枝梢叶：沿末端小枝的叶序螺旋 ----
    tip_budget = R["cards_total"] * (1.0 - R["cards_vol_frac"])
    for i, tip in enumerate(tips):
        pos, tdir, _depth, twig = tip
        if lobes and _lobe_cover(pos, lobes) > 1.12:
            continue                     # 冠外的裸枝不挂叶，露出枝干结构
        acc += tip_budget * wts[i] / tot
        k = int(acc) - made
        made += k
        if k <= 0:
            continue
        rp = list(reversed(twig)) if len(twig) > 1 else [pos]
        lens, s = [], 0.0
        for q in range(len(rp) - 1):
            s += (rp[q + 1] - rp[q]).length
            lens.append(max(s, 1e-5))
        span = R["twig_len"]
        roll = rng_fx.uniform(0.0, 2.0 * math.pi)
        oh = Vector((pos.x - canopy_center.x, pos.y - canopy_center.y, 0.0))
        if oh.length > 1e-6:
            oh.normalize()
        for j in range(k):
            at = span * (((j + 0.5) / k) ** 0.75)
            base, loc = pos.copy(), tdir.copy()
            if lens and at > 0.0:
                if at < lens[-1]:
                    q = 0
                    while q < len(lens) - 1 and lens[q] < at:
                        q += 1
                    a0 = lens[q - 1] if q > 0 else 0.0
                    f = (at - a0) / max(1e-5, lens[q] - a0)
                    base = rp[q].lerp(rp[q + 1], f)
                    loc = (rp[q + 1] - rp[q]).normalized()
                else:
                    base = rp[-1]
                    loc = ((rp[-1] - rp[-2]).normalized()
                           if len(rp) > 1 else tdir.copy())
            ang = roll + math.radians(R["phyllo"]) * j + rng_fx.uniform(-0.30, 0.30)
            sd = loc.cross(up)
            if sd.length < 1e-5:
                sd = Vector((1.0, 0.0, 0.0))
            sd.normalize()
            hz = sd * math.cos(ang) + sd.cross(loc).normalized() * math.sin(ang)
            hz.normalize()
            if oh.length > 1e-6 and hz.dot(oh) < 0.0:
                hz = -hz
            dr = math.radians(rng_fx.uniform(*R["droop"]))
            ax = (hz * math.cos(dr) - up * math.sin(dr)).normalized()
            nrm = sd.cross(ax).normalized()
            rl = math.radians(rng_fx.uniform(-R["leaf_roll"], R["leaf_roll"]))
            nrm = _roll_about(ax, nrm, rl)
            ln = rng_fx.uniform(*R["card_len"])
            wr = rng_fx.uniform(*R["card_wid"])
            base = base + hz * 0.015 + Vector((rng_fx.uniform(-0.02, 0.02),
                                              rng_fx.uniform(-0.02, 0.02),
                                              rng_fx.uniform(-0.02, 0.02)))
            br = 1.0 + rng_fx.uniform(-R["leaf_bright"], R["leaf_bright"])
            sh = _ao_factor(base, ao_ctx) * br * zfac(base)
            emit(base, ax, nrm, ln, wr, sh)

    # ---- 2) 体积叶：实际冠椭球半径的 vol_r 壳层内均匀散布 ----
    n_vol = int(round(R["cards_total"] * R["cards_vol_frac"]))
    if n_vol > 0:
        ex = [abs(t[0].x - canopy_center.x) for t in tips]
        ey = [abs(t[0].y - canopy_center.y) for t in tips]
        ez = [abs(t[0].z - canopy_center.z) for t in tips]
        mx, my, mz = max(ex) or 1.0, max(ey) or 1.0, max(ez) or 1.0
        skirt = float(design.get("skirt", 0.0)) if design else 0.0
        for _j in range(n_vol):
            _lc, _lr = canopy_center, None
            if lobes:
                _lc, _lr = lobes[rng_fx.randrange(len(lobes))]
                mx, my, mz2 = _lr
            else:
                mz2 = mz
            z_floor = _lc.z - mz2 * R["vol_z"] * max(0.0, 1.0 - 2.0 * skirt)
            base = None
            for _try in range(8):
                u = Vector((rng_fx.gauss(0.0, 1.0), rng_fx.gauss(0.0, 1.0),
                            rng_fx.gauss(0.0, 1.0)))
                if u.length < 1e-6:
                    u = Vector((0.0, 0.0, 1.0))
                u.normalize()
                rr = rng_fx.uniform(*R["vol_r"])
                cand = _lc + Vector((u.x * mx, u.y * my,
                                     u.z * mz2 * R["vol_z"])) * rr
                if skirt <= 0.0 or cand.z >= z_floor:
                    base = cand
                    break
            if base is None:
                continue
            yaw = rng_fx.uniform(0.0, 2.0 * math.pi)
            hz = Vector((math.cos(yaw), math.sin(yaw), 0.0))
            dr = math.radians(rng_fx.uniform(*R["vol_droop"]))
            ax = (hz * math.cos(dr) - up * math.sin(dr)).normalized()
            sd = ax.cross(up)
            if sd.length < 1e-5:
                sd = Vector((1.0, 0.0, 0.0))
            sd.normalize()
            # 随机滚转：叶片平面绕自身长轴任意角，不再统一朝天
            nrm = _roll_about(ax, sd, rng_fx.uniform(0.0, 2.0 * math.pi))
            ln = rng_fx.uniform(*R["card_len"])
            wr = rng_fx.uniform(*R["card_wid"])
            br = 1.0 + rng_fx.uniform(-R["leaf_bright"], R["leaf_bright"])
            sh = _ao_factor(base, ao_ctx) * br * zfac(base)
            emit(base, ax, nrm, ln, wr, sh)
            made += 1
    return made


def make_shell_tubes(specs, width, outline_mat, name):
    """同心描边壳（???3 轮）：与本体共用中心线，半径统一 +width，低分辨率独立成型???
    为什么改：第 2 轮沿本体「逐顶点平滑法线」外移。在分叉腋部/板根凹处顶点法线
    会互相抵消甚至反向，壳局部沉进本体（黑边一侧消失、一侧变粗，v2 近景实测）???    同心管不依赖法线：同一弧长上壳半径 = r+width > r，只???        width > r_shell·(1 - cos(pi/n_shell))          （多边形内切半径亏量???    壳就严格包住本体，且**壳与本体零穿???*（同一中心线、半径单调大）???    代价：壳面数由本体决定改为独立控制（16/10 边），比 1:1 复制便宜一个数量级???
    specs: [(pts, radii, bevel_res, res_u, caps), ...]
    返回 (obj, report)：report 给出每个部件的覆盖率与最小余量???    """
    groups = {}
    margins = []
    worst = (9.0, 0, 0.0)
    for pts, radii, bevel_res, res_u, _caps in specs:
        g = groups.setdefault((bevel_res, res_u), [])
        g.append((pts, radii))
        n_shell = 2 * bevel_res + 4
        inr = math.cos(math.pi / n_shell)          # 壳多边形内切/外接半径???
        for r in radii:
            m = (r + width) * inr - r              # 本体顶点到壳内切面的余量
            margins.append(m)
            if m < worst[0]:
                worst = (m, n_shell, r)
    verts, faces = [], []
    for (bevel_res, res_u), items in sorted(groups.items()):
        bt = CurveBatchR(name + "_src", bevel_res, res_u, caps=False)
        for pts, radii in items:
            bt.add(pts, [r + width for r in radii])
        src = curves_to_mesh(bt.finish(outline_mat))
        base = len(verts)
        for v in src.data.vertices:
            verts.append((v.co.x, v.co.y, v.co.z))
        for pl in src.data.polygons:
            faces.append(tuple(base + i for i in reversed(list(pl.vertices))))
        bpy.data.objects.remove(src, do_unlink=True)
    if not verts:
        return None, {"n": 0, "min_margin": 0.0, "covered": 0.0}
    obj = _mk_obj(name, verts, faces, outline_mat)
    # 描边壳不写顶点色：材质是恒定深色（baseColorFactor），不引???Col???    # 若保留一???Col，glTF 导出器会因为「材质未引用顶点色」而同时写???    # COLOR_0 + COLOR_1（实???2,050 顶点???8 B），verify_glb 会报 color1=YES???
    for a in list(obj.data.color_attributes):
        obj.data.color_attributes.remove(a)
    rep = {"n": len(margins), "min_margin": min(margins) if margins else 0.0,
           "covered": (sum(1 for m in margins if m > 0.0) / len(margins)) if margins else 0.0,
           "worst": worst}
    return obj, rep


def _build_species_realistic(seed, species_key, render_path=None,
                             export_path=None, scale=1.0):
    """oak 写实管线??? 个对???/ 3 ???prim / 3 个材质。返回统???dict???"""
    global PARAMS
    R = REAL
    _d2 = _d2_begin(species_key)
    sp = SPECIES[species_key]
    v = VARIANTS[sp["variant"]]
    p = copy.deepcopy(BASE_PARAMS)
    p.update(v.get("shape", {}))
    form = dict(sp.get("form", {}))
    sc_over = form.pop("sc", None)
    p.update(form)
    if sc_over:
        p["sc"].update(sc_over)
    p = _apply_scale(p, scale)
    for _k in ("trunk_h", "trunk_bevel", "root_bevel", "amp", "leaf_r"):
        if _k in R:
            p[_k] = R[_k]
    if "sc" in R:
        for _k in ("influence_dist", "kill_dist", "step", "leaf_radius", "root_radius"):
            if _k in R["sc"]:
                p["sc"][_k] = R["sc"][_k]
    PARAMS = p

    t0 = time.time()
    rng = random.Random(seed)
    rng_fx = random.Random((seed * 2654435761) & 0xFFFFFFFF)   # 独立装饰 RNG
    print(f"[game_tree] species={species_key}({v['label']}) seed={seed} mode=realistic")

    clear_scene()
    mats = build_materials(v)

    trunk_c = CurveBatchR("GT_Trunk", R["trunk_bevel_res"], R["trunk_res_u"],
                          caps=R.get("trunk_caps", False))
    coarse_c = CurveBatchR("GT_Branches", R["coarse_bevel_res"], R["coarse_res_u"])
    fine_c = CurveBatchR("GT_Twigs", R["fine_bevel_res"], R["fine_res_u"])
    root_c = CurveBatchR("GT_RootsRaw", R["root_bevel_res"], R["root_res_u"],
                         caps=R.get("root_caps", False))

    trunk_pts, trunk_radii = make_trunk_r(rng, trunk_c)
    root_rad_pts, root_tubes = make_roots_r(rng, root_c)
    rad_pts = ([(p, r) for p, r in zip(trunk_pts, trunk_radii)]
               + root_rad_pts)

    h = PARAMS["trunk_h"]
    b0 = max(1, int(len(trunk_pts) * PARAMS["branch_start"]))
    sc_origin = trunk_pts[b0]
    canopy_center = trunk_pts[-1] + Vector((0.0, 0.0, h * PARAMS["canopy_lift"]))
    canopy_size = (h * PARAMS["canopy_dx"], h * PARAMS["canopy_dy"],
                   h * PARAMS["canopy_dz"])
    _hm, _wm, _dzm2 = _D2_SCALE[-1] if _D2_SCALE else (1.0, 1.0, 1.0)
    if _wm != 1.0:
        # wm squeezes the crown width (x/y), dzm stretches its thickness (z)
        _dzm = _dzm2
        canopy_size = (canopy_size[0] * _wm, canopy_size[1] * _wm, canopy_size[2] * _dzm)
    if _d2:
        PARAMS["branch_start"] = _d2.get("bstart", PARAMS["branch_start"])
        if "nin" in _d2:
            PARAMS["sc"]["n_initial"] = int(_d2["nin"])
        if "iup" in _d2:
            PARAMS["sc"]["initial_up"] = float(_d2["iup"])
        canopy_center = trunk_pts[-1] + Vector(
            (0.0, 0.0, h * PARAMS["canopy_lift"] * _d2.get("clift", 1.0)))
        canopy_size = (canopy_size[0] * _d2.get("cdx", 1.0),
                       canopy_size[1] * _d2.get("cdy", 1.0),
                       canopy_size[2] * _d2.get("cdz", 1.0))
    lobes_d2 = _make_lobes(rng, canopy_center, canopy_size, _d2) if _d2 else None
    limbs_d2 = None
    if _d2 and _d2.get("limbs", 0):
        _nl = max(2, int(PARAMS["sc"]["n_initial"]))
        _span = float(_d2.get("limb_span", 0.20))
        _i0 = b0
        _i1 = min(len(trunk_pts) - 2,
                  b0 + max(1, int(len(trunk_pts) * _span)))
        _pick = [_i0 + int(round(j * (_i1 - _i0) / max(1, _nl - 1)))
                 for j in range(_nl)]
        limbs_d2 = []
        for _j, _ix in enumerate(_pick):
            _p, _r = trunk_pts[_ix], trunk_radii[_ix]
            _a = 2.0 * math.pi * _j / _nl + rng.uniform(-0.5, 0.5)
            _out = Vector((math.cos(_a), math.sin(_a), 0.0))
            limbs_d2.append((_p + _out * _r * 0.55, _out,
                             _r * float(_d2.get("limb_r", 0.85))))
    nodes, tips = space_colonization_r(rng, sc_origin, canopy_center, canopy_size,
                                       lobes_d2, limbs_d2)
    rad_pts += [(nd["pos"], nd["radius"]) for nd in nodes]
    chains = _collect_chains(nodes, R["coarse_depth"] + 1)
    shell_raw = []
    n_splines = _emit_chains(chains, sc_origin, PARAMS["sc"]["root_radius"],
                             coarse_c, fine_c, shell_raw=shell_raw)

    # ---- 本体桶：???+ 主枝 + 细枝 + ???+ 苔藓 ----
    body = RealBatch("GT_Body")
    for cb, tag in ((trunk_c, "bark"), (coarse_c, "bark"),
                    (fine_c, "twig"), (root_c, "root")):
        src = curves_to_mesh(cb.finish(mats["bark"]))
        _bake_mesh_into(src, body, tag)
        bpy.data.objects.remove(src, do_unlink=True)
    body.tag = "moss"
    add_moss_r(rng, mats, body)

    tree_rgb = {k: _bsdf_rgb(mats[k]) for k in ("bark", "root", "moss")}
    tree_rgb["twig"] = tree_rgb["bark"]        # 细枝与干同色，只是不进描边壳
    body_rgb = tuple(max(tree_rgb[k][i] for k in tree_rgb) for i in range(3))
    leaf_rgb = {k: _bsdf_rgb(mats[k]) for k in ("leaf", "leaf2", "accent")}
    fol_rgb = tuple(max(leaf_rgb[k][i] for k in leaf_rgb) for i in range(3))

    # ---- 叶片???----
    fol = RealBatch("GT_Foliage")
    ao_ctx = _make_ao_ctx([nd["pos"] for nd in nodes], canopy_center, canopy_size)
    n_cards = _leaves_cards_r(rng, rng_fx, mats, fol, tips, v, ao_ctx,
                              canopy_center, fol_rgb, lobes=lobes_d2,
                              design=_d2)

    body_obj = _mk_obj("GT_Body", body.verts, body.faces,
                       _bucket_mat("GT_Body", body_rgb, 0.9))
    fol_obj = _mk_obj("GT_Foliage", fol.verts, fol.faces,
                      _bucket_mat("GT_Foliage", fol_rgb, 0.8, cull=False))

    n_moved, max_grad = _displace_body(body_obj, body, rad_pts)
    print(f"[game_tree] realistic: bark_disp moved={n_moved}/"
          f"{len(body_obj.data.vertices)} verts max_grad={max_grad:.3f} "
          f"({'OK <0.9' if max_grad < 0.9 else 'RISK 翻面'})")

    _write_vcol_real(body_obj, body, tree_rgb, body_rgb,
                     lambda part, co: _shade_body(part, co, ao_ctx))
    _write_vcol_real(fol_obj, fol, {"leaf": fol_rgb}, fol_rgb,
                     lambda part, co: 1.0)

    _shade_smooth(body_obj, R["smooth_angle"])
    _shade_smooth(fol_obj, R["smooth_angle"])

    # 同心描边壳（???+ ???+ 粗枝）：半径统一 +outline_R，低分辨率独立成???
    W = R["outline_R"]
    shell_specs = [(trunk_pts, trunk_radii, R["trunk_shell_bevel_res"],
                    R["trunk_shell_res_u"], False)]
    shell_specs += [(pts, rad, R["root_shell_bevel_res"], R["root_shell_res_u"],
                     False) for pts, rad in root_tubes]
    shell_specs += [(pts, rad, R["coarse_shell_bevel_res"],
                     R["coarse_shell_res_u"], False) for pts, rad in shell_raw]
    shell_obj, shell_rep = make_shell_tubes(shell_specs, W, mats["outline"],
                                            "GT_Outline")
    if shell_obj is not None:
        _shade_smooth(shell_obj, R["smooth_angle"])
        print(f"[game_tree] realistic: shell samples={shell_rep['n']} "
              f"min_margin={shell_rep['min_margin'] * 1000:.1f}mm "
              f"coverage={shell_rep['covered'] * 100:.2f}% "
              f"worst(n={shell_rep['worst'][1]},r={shell_rep['worst'][2]:.3f})")

    # >>> B3_DECOR  (apply_b3.py 生成，勿手改)
    deco_rep = {}
    if v.get("fruits") or v.get("crystals"):
        dmb = MeshBatch(PARAMS["color_noise_amp"], PARAMS["color_noise_scale"])
        cpos = sorted((nd["pos"] for nd in nodes), key=lambda q: q.z)
        outer = cpos[-max(12, len(cpos) // 4):] or cpos
        if v.get("fruits"):
            deco_rep["fruits"] = add_fruits(outer, rng_fx, mats, dmb, v["fruits"])
        if v.get("crystals"):
            deco_rep["crystals"] = add_crystals(outer, rng_fx, mats, dmb,
                                                v["crystals"], PARAMS["trunk_h"])
        deco_objs = dmb.flush()
        deco_tris = sum(sum(len(pl.vertices) - 2 for pl in ob.data.polygons)
                        for ob in deco_objs)
        print(f"[game_tree] realistic: decor={deco_rep} tris={deco_tris}")
    # <<< B3_DECOR

    def _tri_of(me):
        # n-gon 扇形三角化：k 边面 ???k-2 三角（与导出器一致，卡片???6 边面???
        return sum(len(pl.vertices) - 2 for pl in me.polygons)

    body_tris = _tri_of(body_obj.data)
    fol_tris = _tri_of(fol_obj.data)
    shell_tris = _tri_of(shell_obj.data) if shell_obj else 0
    print(f"[game_tree] realistic: nodes={len(nodes)} tips={len(tips)} "
          f"chains={len(chains)} splines={n_splines} cards={n_cards}")
    print(f"[game_tree] realistic: body_tris={body_tris} (bark/root) "
          f"foliage_tris={fol_tris} shell_tris={shell_tris} "
          f"lod0_body={body_tris + fol_tris} shell_ratio="
          f"{(shell_tris / float(body_tris + fol_tris)) if body_tris + fol_tris else 0:.3f}")
    print(f"[game_tree] realistic: verts body={len(body_obj.data.vertices)} "
          f"foliage={len(fol_obj.data.vertices)} "
          f"shell={len(shell_obj.data.vertices) if shell_obj else 0}")

    _apply_fit(species_key)
    _d2_end()
    maxz, span, _nv = _measure_scene()
    print(f"[game_tree] size: h={maxz:.2f}m span={span:.2f}m")
    dm = MeshBatch(PARAMS["color_noise_amp"], PARAMS["color_noise_scale"])
    _render_and_export(mats, dm, maxz, span, render_path, export_path)

    return {"species": species_key, "seed": seed, "scale": scale,
            "nodes": len(nodes), "tips": len(tips), "cards": n_cards,
            "body_tris": body_tris, "foliage_tris": fol_tris,
            "shell_tris": shell_tris, "maxz": maxz, "span": span,
            "seconds": time.time() - t0}


def main():
    global PLAIN
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed = 1
    variant = None
    species = None
    do_all = False
    render_path = None
    export_path = None
    outdir = None
    scale = 1.0
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--all":
            do_all = True
            i += 1
        elif arg == "--plain":
            PLAIN = True            # 强制旧路径（对照基准用）
            i += 1
        elif arg == "--variant" and i + 1 < len(argv):
            variant = argv[i + 1]
            if variant not in VARIANTS:
                print(f"[game_tree] unknown --variant {variant!r}; "
                      f"legal variants = {sorted(VARIANTS)}", file=sys.stderr)
                raise SystemExit(64)
            i += 2
        elif arg == "--species" and i + 1 < len(argv):
            species = argv[i + 1]
            if species not in SPECIES:
                print(f"[game_tree] unknown --species {species!r}; "
                      f"legal species = {sorted(SPECIES)}", file=sys.stderr)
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
        elif arg == "--scale" and i + 1 < len(argv):
            scale = float(argv[i + 1])
            i += 2
        else:
            seed = int(arg)
            i += 1

    script_dir = os.path.dirname(os.path.abspath(__file__))
    if outdir is None:
        outdir = os.path.normpath(os.path.join(script_dir, "..", "previews"))

    # 统一构建目标序列 (kind, key)：先 5 个异世界变体，再 6 个现实树种???    # 种子固定 seed + idx*101（与 godot/tools/export_all.py ???MANIFEST 一致）???
    builds = ([("variant", k) for k in BASE_VARIANTS]
              + [("species", k) for k in SPECIES])
    if variant is not None:
        builds = [b for b in builds if b == ("variant", variant)] or builds
    if species is not None:
        builds = [b for b in builds if b == ("species", species)] or builds

    results = []
    if do_all:
        for idx, (kind, key) in enumerate(builds):
            sd = seed + idx * 101
            rp = os.path.join(outdir, f"tree_{key}.png")
            if kind == "variant":
                results.append(build_tree(sd, key, render_path=rp, scale=scale))
            else:
                results.append(build_species(sd, key, render_path=rp, scale=scale))
        print("\n[game_tree] ===== 批量结果 =====")
        for r in results:
            key = r.get("variant") or r.get("species")
            print(f"  {key:<10} seed={r['seed']:<5} h={r['h']}m span={r['span']}m "
                  f"verts={r['verts']} deco={r['deco']}")
    elif species is not None:
        if species not in SPECIES:
            species = "pine"
        results.append(build_species(seed, species, render_path=render_path,
                                     export_path=export_path, scale=scale))
    else:
        if variant is None or variant not in VARIANTS:
            variant = "verdant"
        results.append(build_tree(seed, variant, render_path=render_path,
                                  export_path=export_path, scale=scale))


if __name__ == "__main__":
    main()
