"""世界树程序化生成系统 — 纯 bpy 管线（独立脚本，不依赖项目内其它模块）。

流水线
======
参数输入 -> 场景清理 -> 材质系统 -> 主干曲线 -> 板根系统
        -> 递归分支生成 -> 末端叶团 -> 生物/建筑装饰 -> 相机灯光

核心决策（对应技术文档）
========================
- 枝干用 Bezier 曲线 + bevel_depth 生成管状几何，bezier_point.radius 控制粗细渐变
- 分支用递归 grow_branch()：每层收窄 + 旋转 + 向上偏置（分形 L-system 简化版）
- 树干扭曲用三频正弦叠加（Perlin 简化版），相位随机
- 几何全部 from_pydata 构造，全程不调用 bpy.ops，避免 context 依赖

性能优化（对应文档"性能瓶颈"一节）
==================================
文档指出瓶颈不是曲线而是大量独立 UV 球（叶/苔藓/花），并建议同材质合并成一个 mesh。
据此本实现不再逐个建对象，而是按材质**批处理合并**：

- MeshBatch  : 同材质的所有球/盒/棱锥累积到一份顶点面数据，最后每材质只出 1 个对象
- CurveBatch : 同材质的所有曲线段累积成一份 curve 数据的多条 spline，
               bevel_depth 取 1.0、把绝对半径写进 bezier_point.radius（半径仍是乘数，
               基数为 1 即绝对值），粗细渐变不受影响

效果：对象数从上千降到个位数（曲线 2 个 + 网格按材质 8 个），生成与渲染都更快。

运行
====
    blender --background --factory-startup --python world_tree.py -- [seed] [--render <png>]
"""

import math
import os
import random
import sys
import time

import bpy
import bmesh
from mathutils import Quaternion, Vector

# ================================================================ 参数输入

PARAMS = dict(
    trunk_h=50.0,            # 主干高度（40~70 更高耸）
    trunk_bevel=3.0,         # 主干管半径（2.5~4.0 更粗）
    trunk_bevel_res=4,       # 管边数，越大越圆
    amp=(2.8, 0.9, 0.35),    # 三频正弦振幅（1.0~5.0 更夸张扭曲）
    n_roots=6,               # 板根数量
    root_bevel=2.0,          # 板根管半径（1.5~3.0 更壮）
    max_depth=5,             # 递归层数（4~6 树冠更密）
    limbs=(2, 3),            # 每节点子枝数（3,4 分支更多）
    len_scale=(0.60, 0.78),  # 每层长度缩放
    rad_scale=(0.52, 0.70),  # 每层半径缩放
    spread_deg=(30.0, 50.0), # 分叉张角
    up_bias=0.15,            # 向上偏置（树冠收拢）
    leaf_base=5,             # 每节点叶团数 n = leaf_base - depth（3~8 更密）
    leaf_size=0.22,          # 叶团半径 = 叶团基数 × 枝长（越大树冠越蓬）
    first_len=12.0,          # 一级枝长度
    first_rad=1.65,          # 一级枝基部半径
    # 描边（饥荒风 Inverted Hull，硬约束：.glb 内置）
    outline_width=0.18,      # 描边厚度（米），越小越细
    outline_min_r=0.25,      # 半径低于此值的部件不生成描边（避免细节被吞没）
    # 空间殖民算法参数
    sc=dict(
        n_attractors=300,      # 吸引子数量（树冠密度）
        n_initial=6,           # 初始生长方向数
        initial_up=0.35,       # 初始方向的向上分量
        influence_dist=9.0,    # 吸引子影响半径
        kill_dist=2.8,         # 吃掉吸引子的距离
        step=2.0,              # 每次生长步长
        max_iter=70,           # 最大迭代
        up_bias=0.18,          # 向上偏置
        gravity=0.012,         # 重力下垂系数
        leaf_radius=0.18,      # 末端枝半径
        root_radius=1.5,       # 初始枝半径（与主干衔接）
        radius_fat=1.06,       # 管道模型加粗系数
    ),
    # 装饰概率（每个 platform 独立采样，避免重复）
    p_bird=0.30,
    p_squirrel=0.30,
    p_house=0.15,
)

# ================================================================ 材质系统

def make_mat(name, color, rough=0.85, emission=None, emission_strength=1.0):
    """Principled BSDF 纯色材质（Blender 原生节点，零外部依赖）。"""
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = color
    bsdf.inputs["Roughness"].default_value = rough
    if emission is not None:
        bsdf.inputs["Emission Color"].default_value = emission
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return m


def build_materials():
    mats = dict(
        bark=make_mat("WT_Bark", (0.30, 0.23, 0.16, 1.0), 0.9),
        root=make_mat("WT_Root", (0.25, 0.18, 0.13, 1.0), 0.95),
        leaf=make_mat("WT_Leaf", (0.34, 0.43, 0.25, 1.0), 0.8),
        leaf2=make_mat("WT_Leaf2", (0.42, 0.47, 0.29, 1.0), 0.8),
        leaf_warm=make_mat("WT_LeafWarm", (0.72, 0.52, 0.22, 1.0), 0.75),
        bird=make_mat("WT_Bird", (0.76, 0.63, 0.41, 1.0), 0.7),
        squir=make_mat("WT_Squirrel", (0.55, 0.40, 0.28, 1.0), 0.75),
        house=make_mat("WT_House", (0.50, 0.38, 0.26, 1.0), 0.85),
        roof=make_mat("WT_Roof", (0.45, 0.26, 0.21, 1.0), 0.9),
        moss=make_mat("WT_Moss", (0.28, 0.35, 0.18, 1.0), 0.85),
        ground=make_mat("WT_Ground", (0.42, 0.38, 0.28, 1.0), 0.95),
    )
    # 树皮程序化纹理：Noise → Bump → Normal（不依赖贴图，纯节点）
    _add_bark_noise(mats["bark"])
    # 描边材质：纯黑 emission，不受光照。Inverted Hull 原理：描边壳法线已翻转，
    # 开启背面剔除后只渲染外层背面（朝相机方向），形成边缘黑边
    outline = make_mat("WT_Outline", (0.02, 0.02, 0.02, 1.0), rough=1.0,
                       emission=(0.02, 0.02, 0.02, 1.0), emission_strength=1.0)
    outline.use_backface_culling = True
    mats["outline"] = outline
    return mats


def _add_bark_noise(mat):
    """给树皮材质加程序化凹凸：低频大裂纹 + 高频细纹。"""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    # 低频裂纹
    noise1 = nt.nodes.new("ShaderNodeTexNoise")
    noise1.inputs["Scale"].default_value = 3.0
    noise1.inputs["Detail"].default_value = 8.0
    # 高频细纹
    noise2 = nt.nodes.new("ShaderNodeTexNoise")
    noise2.inputs["Scale"].default_value = 18.0
    noise2.inputs["Detail"].default_value = 4.0
    # 混合两个噪声
    mix = nt.nodes.new("ShaderNodeMixRGB")
    mix.blend_type = "MULTIPLY"
    mix.inputs["Fac"].default_value = 0.6
    nt.links.new(noise1.outputs["Fac"], mix.inputs[1])
    nt.links.new(noise2.outputs["Fac"], mix.inputs[2])
    # 转凹凸
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.4
    bump.inputs["Distance"].default_value = 0.15
    nt.links.new(mix.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])


# ================================================================ 场景清理

def clear_scene():
    """手工删除数据块 —— 不用 bpy.ops.wm.read_factory_settings（避免 context）。"""
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.curves, bpy.data.materials,
                 bpy.data.lights, bpy.data.cameras):
        for block in list(coll):
            coll.remove(block)


# ================================================================ 批处理几何

class MeshBatch:
    """同材质几何合并：所有球/盒/棱锥累积顶点面，flush 时每材质只建 1 个对象。

    顶点在加入时就按 loc / scale / 绕 Z 旋转变换好，对象本身无变换，
    合并后的包围盒就是真实包围盒（后面量尺寸、摆相机直接可用）。
    """

    def __init__(self):
        self.groups = {}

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
            mesh = bpy.data.meshes.new("WT_M_" + key)
            mesh.from_pydata(g["verts"], [], g["faces"])
            mesh.update()
            mesh.materials.append(g["mat"])
            obj = bpy.data.objects.new("WT_M_" + key, mesh)
            bpy.context.scene.collection.objects.link(obj)
            objs.append(obj)
        self.groups.clear()
        return objs


class CurveBatch:
    """同材质曲线合并：多段 spline 进同一份 curve 数据。

    bevel_depth 固定 1.0，绝对半径写进 bezier_point.radius —— radius 是 bevel_depth
    的乘数，基数为 1 就等于绝对半径，粗细渐变照常生效。
    """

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
    """把曲线对象的管状几何转成 mesh（用 to_mesh + bmesh，不用 bpy.ops）。

    to_mesh 取的是求值后的 bevel 几何，坐标系是对象本地空间（我们用绝对坐标，
    对象在原点，所以就是世界坐标）。返回新建的 mesh 对象（已替换场景中的曲线对象）。
    """
    depsgraph = bpy.context.evaluated_depsgraph_get()
    eval_mesh = curve_obj.to_mesh(depsgraph=depsgraph)
    bm = bmesh.new()
    bm.from_mesh(eval_mesh)
    bm.normal_update()
    new_mesh = bpy.data.meshes.new(curve_obj.name)
    bm.to_mesh(new_mesh)
    bm.free()
    curve_obj.to_mesh_clear()

    # Object.data 类型不能跨类型赋值，必须新建 mesh 对象并替换
    new_obj = bpy.data.objects.new(curve_obj.name, new_mesh)
    new_obj.matrix_world = curve_obj.matrix_world.copy()
    for mat in curve_obj.data.materials:
        new_mesh.materials.append(mat)

    coll = curve_obj.users_collection[0]
    coll.objects.link(new_obj)
    coll.objects.unlink(curve_obj)
    bpy.data.objects.remove(curve_obj, do_unlink=True)
    return new_obj


def add_inverted_hull(mesh_obj, outline_mat, width, min_r=0.0):
    """为 mesh 对象生成 Inverted Hull 反壳描边。

    原理：复制顶点沿法线外移 width → 面绕序翻转 → 黑色 emission 材质。
    描边壳与原 mesh 共对象的两个材质槽，导出 .glb 时描边几何内置其中。

    min_r：按顶点原距（|co|）粗略估计部件尺寸，低于 min_r 的顶点不外移，
    让小尺寸叶/花不被黑边吞没（对应项目约束"小尺寸构件跳过描边"）。
    """
    bm = bmesh.new()
    bm.from_mesh(mesh_obj.data)
    bm.normal_update()

    verts = [v.co.copy() for v in bm.verts]
    norms = [v.normal.copy() for v in bm.verts]
    n = len(verts)

    # 描边顶点：沿法线外移；太小的部件不动
    outline_verts = []
    for v, no in zip(verts, norms):
        if v.length < min_r:
            outline_verts.append(v.copy())
        else:
            outline_verts.append(v + no * width)

    # 原面 + 描边面（描边面绕序翻转，法线朝内 → 从外面看是背面，关闭背面剔除后可见）
    faces = [[v.index for v in f.verts] for f in bm.faces]
    outline_faces = [list(reversed(f)) for f in faces]
    bm.free()

    all_verts = verts + outline_verts
    all_faces = faces + [tuple(i + n for i in f) for f in outline_faces]

    mesh = bpy.data.meshes.new(mesh_obj.name + "_outlined")
    mesh.from_pydata(all_verts, [], all_faces)
    mesh.update()
    mesh.materials.append(mesh_obj.data.materials[0] if mesh_obj.data.materials else None)
    mesh.materials.append(outline_mat)

    # 给描边面分配第二个材质槽（索引 1）
    for i in range(len(faces), len(all_faces)):
        mesh.polygons[i].material_index = 1

    old = mesh_obj.data
    mesh_obj.data = mesh
    if old.users == 0:
        bpy.data.meshes.remove(old)
    return mesh_obj


# ================================================================ 基础几何（纯数据）

def sphere_geo(lat=6, lon=8):
    """手写经纬球的顶点面（单位球）—— 不调用 bpy.ops，context-free 永不卡死。"""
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
            faces.append((a, b, c, d))
    return verts, faces


def icosphere_geo(subdiv=1):
    """二十面体球（细分1次=42顶点80面）。面分布均匀，无 UV 球两极汇聚。

    用于叶子，比 UV 球更自然。
    """
    t = (1.0 + math.sqrt(5.0)) / 2.0
    verts = [
        (-1, t, 0), (1, t, 0), (-1, -t, 0), (1, -t, 0),
        (0, -1, t), (0, 1, t), (0, -1, -t), (0, 1, -t),
        (t, 0, -1), (t, 0, 1), (-t, 0, -1), (-t, 0, 1),
    ]
    # 归一化到单位球
    verts = [tuple(vi / math.sqrt(v[0]**2 + v[1]**2 + v[2]**2) for vi in v)
             for v in verts]
    faces = [
        (0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11),
        (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
        (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9),
        (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1),
    ]
    # 细分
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


def box_geo(size):
    """八顶点盒子（法线已按外向绕序排好）。"""
    sx, sy, sz = size[0] * 0.5, size[1] * 0.5, size[2] * 0.5
    verts = [(-sx, -sy, -sz), (sx, -sy, -sz), (sx, sy, -sz), (-sx, sy, -sz),
             (-sx, -sy, sz), (sx, -sy, sz), (sx, sy, sz), (-sx, sy, sz)]
    faces = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
             (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    return verts, faces


def pyramid_geo(rx, ry, rh):
    """四棱锥顶篷（底面开口，扣在屋子上）。"""
    verts = [(-rx, -ry, 0.0), (rx, -ry, 0.0), (rx, ry, 0.0), (-rx, ry, 0.0),
             (0.0, 0.0, rh)]
    faces = [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)]
    return verts, faces


def add_sphere(batch, mat, loc, scale, lat=6, lon=8):
    batch.add(mat, *sphere_geo(lat, lon), loc=loc, scale=scale)


_ICOSPHERE_CACHE = None


def add_icosphere(batch, mat, loc, scale):
    """添加 icosphere（缓存几何，只计算一次）。"""
    global _ICOSPHERE_CACHE
    if _ICOSPHERE_CACHE is None:
        _ICOSPHERE_CACHE = icosphere_geo(subdiv=1)
    batch.add(mat, *_ICOSPHERE_CACHE, loc=loc, scale=scale)


def add_box(batch, mat, loc, size, rz=0.0):
    batch.add(mat, *box_geo(size), loc=loc, rz=rz)


def add_pyramid(batch, mat, loc, rx, ry, rh, rz=0.0):
    batch.add(mat, *pyramid_geo(rx, ry, rh), loc=loc, rz=rz)


# ================================================================ 曲线建模

def _twist(t, phase, amps):
    """三频正弦叠加：低频定走势、中频增自然、高频去规则。

    整体乘 t 让基部位移为 0（树根固定在原点），越往上摆动越大。
    """
    return (math.sin(t * math.pi * 1.3 + phase[0]) * amps[0]
            + math.sin(t * math.pi * 2.7 + phase[1]) * amps[1]
            + math.sin(t * math.pi * 4.8 + phase[2]) * amps[2]) * t


def make_trunk(rng, curves):
    """主干：12 段采样的扭曲 Bezier 曲线，底部粗、顶部细（绝对半径）。"""
    h = PARAMS["trunk_h"]
    bevel = PARAMS["trunk_bevel"]
    ph_x = [rng.uniform(0, 6.283) for _ in range(3)]
    ph_y = [rng.uniform(0, 6.283) for _ in range(3)]
    amps = PARAMS["amp"]
    segs = 12
    pts, radii = [], []
    for i in range(segs + 1):
        t = i / segs
        x = _twist(t, ph_x, amps)
        y = _twist(t, ph_y, amps)
        pts.append(Vector((x, y, h * t)))
        radii.append(bevel * (1.0 - 0.5 * t))   # 顶部半径 = 0.5 * bevel
    curves.add(pts, radii)
    return pts[-1]


def make_roots(rng, curves):
    """板根系统：从树干基部向外弧线落到地面。"""
    n = PARAMS["n_roots"]
    bevel = PARAMS["root_bevel"]
    r_base = PARAMS["trunk_bevel"]
    for k in range(n):
        a = 2.0 * math.pi * k / n + rng.uniform(-0.25, 0.25)
        ux, uy = math.cos(a), math.sin(a)
        reach = rng.uniform(5.5, 8.5) * (bevel / 2.0)
        pts = [
            Vector((ux * r_base * 0.7, uy * r_base * 0.7, 3.0)),
            Vector((ux * reach * 0.5, uy * reach * 0.5, 1.5)),
            Vector((ux * reach, uy * reach, 0.05)),
        ]
        curves.add(pts, [bevel * r for r in (0.85, 0.45, 0.10)])


# ================================================================ 空间殖民算法

def _sample_ellipsoid(rng, center, rx, ry, rz, min_r=0.3):
    """椭球内均匀采样一个点（min_r 控制最小半径，让吸引子偏向外层）。"""
    u = rng.random()
    v = rng.random()
    theta = 2.0 * math.pi * u
    phi = math.acos(2.0 * v - 1.0)
    r = rng.uniform(min_r, 1.0) ** (1.0 / 3.0)
    return Vector((
        center[0] + r * rx * math.sin(phi) * math.cos(theta),
        center[1] + r * ry * math.sin(phi) * math.sin(theta),
        center[2] + r * rz * math.cos(phi),
    ))


def space_colonization(rng, origin, canopy_center, canopy_size, curves):
    """空间殖民算法（Runions 2007）生成自然树冠。

    原理：在树冠空间撒吸引子点（模拟光照），生长节点朝最近的吸引子方向延伸，
    靠近后"吃掉"吸引子。竞争生长让树枝自然填充空间，比 L-system 更接近真实。

    粗细用管道模型：radius^2 = sum(children radius^2)，从叶向根回溯。
    返回末端叶点列表和 platform 列表。
    """
    rx, ry, rz = canopy_size
    cfg = PARAMS["sc"]

    # 1. 吸引子点云（椭球内）
    attractors = [_sample_ellipsoid(rng, canopy_center, rx, ry, rz)
                  for _ in range(cfg["n_attractors"])]

    # 2. 初始生长节点（从主干顶部向四周出发）
    nodes = []
    for k in range(cfg["n_initial"]):
        a = 2.0 * math.pi * k / cfg["n_initial"] + rng.uniform(-0.3, 0.3)
        d = Vector((math.cos(a), math.sin(a), cfg["initial_up"])).normalized()
        nodes.append({"pos": origin.copy(), "dir": d, "parent": None,
                      "children": [], "depth": 0})

    # 3. 迭代生长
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
            avg_dir = (avg_dir * 0.85 + node["dir"] * 0.15).normalized()  # 方向惯性

            new_pos = node["pos"] + avg_dir * cfg["step"]
            # 重力下垂（越远离原点越明显）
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

    # 4. 管道模型计算半径（从叶到根回溯）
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

    # 5. 输出曲线段（每段3点带侧弯，避免直线感）+ 收集叶子点和 platforms
    leaf_points = []
    platforms = []
    for node in nodes:
        if node["parent"] is not None:
            s, e = node["parent"]["pos"], node["pos"]
            mid = s.lerp(e, 0.5)
            # 垂直于枝方向的随机侧弯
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
        elif node["depth"] <= 4:
            platforms.append((node["pos"].copy(), node["radius"], node["depth"]))
    return leaf_points, platforms


def _grow_leaves(leaf_points, rng, mats, mesh):
    """在末端节点周围生成叶团：icosphere（无两极汇聚）+ 暖色叶点睛。"""
    for p in leaf_points:
        n = rng.randint(5, 9)
        for _ in range(n):
            off = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1),
                          rng.uniform(-0.6, 0.9))) * rng.uniform(1.5, 3.0)
            r = rng.uniform(1.2, 2.2)
            roll = rng.random()
            if roll < 0.08:                          # 8% 暖色叶点睛
                mat = mats["leaf_warm"]
            elif roll < 0.55:
                mat = mats["leaf"]
            else:
                mat = mats["leaf2"]
            # 叶团略扁，不是正球
            add_icosphere(mesh, mat, tuple(p + off),
                          (r, r, r * rng.uniform(0.7, 0.9)))


# ================================================================ 生物/建筑装饰

def add_bird(loc, mat, rng, mesh):
    off = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0.15))
    p = loc + off
    add_sphere(mesh, mat, tuple(p), (0.22, 0.34, 0.20), lat=5, lon=6)
    add_sphere(mesh, mat, tuple(p + Vector((0, 0.3, 0.16))),
               (0.13, 0.13, 0.13), lat=4, lon=6)


def add_squirrel(loc, mat, rng, mesh):
    off = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0.18))
    p = loc + off
    add_sphere(mesh, mat, tuple(p), (0.25, 0.32, 0.24), lat=5, lon=6)
    add_sphere(mesh, mat, tuple(p + Vector((0, -0.28, 0.28))),
               (0.14, 0.26, 0.30), lat=5, lon=6)


def add_treehouse(loc, mats, rng, mesh):
    """树屋：底座 + 屋身 + 四棱锥顶篷（全部 from_pydata）。"""
    rz = rng.uniform(0, 6.283)
    base_z = loc.z
    add_box(mesh, mats["root"], (loc.x, loc.y, base_z + 0.15),
            (3.4, 3.4, 0.3), rz=rz)
    add_box(mesh, mats["house"], (loc.x, loc.y, base_z + 0.3 + 1.2),
            (3.0, 2.6, 2.4), rz=rz)
    add_pyramid(mesh, mats["roof"], (loc.x, loc.y, base_z + 0.3 + 2.4),
                2.3, 2.0, 1.5, rz=rz)


def decorate(platforms, rng, mats, mesh):
    """每个 platform 按随机概率放鸟 / 松鼠 / 树屋，避免重复。"""
    n = {"bird": 0, "squir": 0, "house": 0}
    for pos, r, depth in platforms:
        # 树屋要粗枝托底（浅层）
        if depth <= 1 and r >= 0.55 and rng.random() < PARAMS["p_house"]:
            add_treehouse(pos, mats, rng, mesh)
            n["house"] += 1
        # 松鼠站中层枝（半径够站脚）
        if 1 <= depth <= 3 and r >= 0.45 and rng.random() < PARAMS["p_squirrel"]:
            add_squirrel(pos, mats["squir"], rng, mesh)
            n["squir"] += 1
        # 鸟偏好外层枝
        if depth >= 2 and rng.random() < PARAMS["p_bird"]:
            add_bird(pos, mats["bird"], rng, mesh)
            n["bird"] += 1
    return n


def add_moss(trunk_top, rng, mats, mesh):
    """苔藓：在树干中下段随机散布绿色小斑块（模拟阴湿面）。"""
    h = PARAMS["trunk_h"]
    n_patches = rng.randint(25, 45)
    for _ in range(n_patches):
        t = rng.uniform(0.05, 0.55)   # 只在下半树干
        z = h * t
        # 偏向北侧（-y），但允许随机
        a = rng.gauss(math.pi * 1.5, 0.8)   # 高斯分布中心在 -y 方向
        r = PARAMS["trunk_bevel"] * (1.0 - 0.5 * t) * rng.uniform(0.85, 1.05)
        x = math.cos(a) * r
        y = math.sin(a) * r
        size = rng.uniform(0.4, 1.1)
        add_sphere(mesh, mats["moss"], (x, y, z),
                   (size, size * 0.4, size), lat=4, lon=6)


def add_ground(mats, mesh):
    """地面：大扁平圆盘，接树根。"""
    # 用圆柱（扁）作为地面，半径 60m，厚 0.5
    r = 60.0
    h = 0.5
    verts = []
    faces = []
    n = 48
    for i in range(n):
        a = 2.0 * math.pi * i / n
        verts.append((math.cos(a) * r, math.sin(a) * r, 0.0))
        verts.append((math.cos(a) * r, math.sin(a) * r, -h))
    verts.append((0, 0, 0.0))     # 顶中心
    verts.append((0, 0, -h))      # 底中心
    top_c, bot_c = 2 * n, 2 * n + 1
    for i in range(n):
        j = (i + 1) % n
        a0, b0 = 2 * i, 2 * i + 1
        a1, b1 = 2 * j, 2 * j + 1
        faces.append((top_c, a0, a1))           # 顶面三角
        faces.append((bot_c, b1, b0))           # 底面三角
        faces.append((a0, b0, b1, a1))          # 侧面
    mesh.add(mats["ground"], verts, faces)


# ================================================================ 相机灯光

def setup_camera_lights(bbox_z, span_xy):
    """斜上方看全树：相机 + 太阳光 + 渐变天空 + 环境光。"""
    cam_data = bpy.data.cameras.new("WT_Cam")
    cam_data.lens = 35.0
    cam_data.clip_start = 0.5
    cam_data.clip_end = 3000.0
    cam = bpy.data.objects.new("WT_Cam", cam_data)
    bpy.context.scene.collection.objects.link(cam)
    dist = max(span_xy, bbox_z) * 1.5
    a = math.radians(28.0)
    cam.location = (math.cos(a) * dist, math.sin(a) * dist,
                    bbox_z * 0.50 + dist * 0.25)
    dirv = Vector((0.0, 0.0, bbox_z * 0.45)) - cam.location
    cam.rotation_euler = dirv.to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.camera = cam

    # 主光：低角度暖光（日落感）
    sun_data = bpy.data.lights.new("WT_Sun", type="SUN")
    sun_data.energy = 4.2
    sun_data.color = (1.0, 0.92, 0.78)
    sun = bpy.data.objects.new("WT_Sun", sun_data)
    sun.rotation_euler = (math.radians(28), 0.0, math.radians(35))
    bpy.context.scene.collection.objects.link(sun)

    # 补光：冷色天光从对侧
    fill_data = bpy.data.lights.new("WT_Fill", type="SUN")
    fill_data.energy = 1.2
    fill_data.color = (0.65, 0.78, 1.0)
    fill = bpy.data.objects.new("WT_Fill", fill_data)
    fill.rotation_euler = (math.radians(50), 0.0, math.radians(-145))
    bpy.context.scene.collection.objects.link(fill)

    # 渐变天空：自上而下 深蓝→浅蓝→地平线暖白
    w = bpy.context.scene.world
    if w is None:
        w = bpy.data.worlds.new("WT_World")
        bpy.context.scene.world = w
    w.use_nodes = True
    nt = w.node_tree
    bg = nt.nodes.get("Background")
    # 用 Gradient + ColorRamp 做垂直渐变
    tex = nt.nodes.new("ShaderNodeTexGradient")
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.0
    ramp.color_ramp.elements[0].color = (0.42, 0.58, 0.82, 1.0)
    ramp.color_ramp.elements[1].position = 1.0
    ramp.color_ramp.elements[1].color = (0.88, 0.84, 0.78, 1.0)
    nt.links.new(tex.outputs["Color"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bg.inputs[0])
    bg.inputs[1].default_value = 1.0
    # 映射渐变方向（从上到下）
    mapping = nt.nodes.new("ShaderNodeMapping")
    coord = nt.nodes.new("ShaderNodeTexCoord")
    nt.links.new(coord.outputs["Generated"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], tex.inputs["Vector"])


def render_preview(path, res=(900, 1100)):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    sc = bpy.context.scene
    engines = [i.identifier for i in
               bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
    sc.render.engine = ("BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in engines
                        else "BLENDER_EEVEE")
    # 开启环境光遮蔽（让树皮凹凸和叶团缝隙更有层次）
    try:
        sc.eevee.use_gtao = True
        sc.eevee.gtao_distance = 4.0
        sc.eevee.use_bloom = True
        sc.eevee.bloom_threshold = 0.8
    except Exception:
        pass
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


# ================================================================ 主流程

def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed = 0
    render_path = None
    export_path = None
    i = 0
    while i < len(argv):
        if argv[i] == "--render" and i + 1 < len(argv):
            render_path = argv[i + 1]
            i += 2
        elif argv[i] == "--export" and i + 1 < len(argv):
            export_path = argv[i + 1]
            i += 2
        else:
            seed = int(argv[i])
            i += 1

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[world_tree] seed={seed}")

    clear_scene()                                    # 1~2. 场景清理
    mats = build_materials()                         # 3. 材质系统

    # 批处理器：曲线按材质两组（树皮/根），网格全部进一个 MeshBatch
    bark_curves = CurveBatch("WT_TrunkBranches", PARAMS["trunk_bevel_res"])
    root_curves = CurveBatch("WT_Roots", PARAMS["trunk_bevel_res"])
    mesh = MeshBatch()

    trunk_top = make_trunk(rng, bark_curves)         # 4. 主干曲线
    make_roots(rng, root_curves)                     # 5. 板根系统

    # 6. 空间殖民算法生成树冠树枝 + 叶子
    canopy_center = trunk_top + Vector((0, 0, 10))
    canopy_size = (26, 26, 17)               # 扁宽椭球树冠
    leaf_points, platforms = space_colonization(
        rng, trunk_top, canopy_center, canopy_size, bark_curves)
    _grow_leaves(leaf_points, rng, mats, mesh)

    deco = decorate(platforms, rng, mats, mesh)      # 7. 生物/建筑装饰
    add_moss(trunk_top, rng, mats, mesh)             # 7.5 苔藓覆盖
    add_ground(mats, mesh)                           # 7.6 地面

    # 合并落地：先出曲线对象，再转 mesh + 反壳描边（饥荒风硬约束）
    bark_obj = bark_curves.finish(mats["bark"])
    root_obj = root_curves.finish(mats["root"])
    bark_obj = curves_to_mesh(bark_obj)
    root_obj = curves_to_mesh(root_obj)
    add_inverted_hull(bark_obj, mats["outline"],
                      PARAMS["outline_width"], PARAMS["outline_min_r"])
    add_inverted_hull(root_obj, mats["outline"],
                      PARAMS["outline_width"], PARAMS["outline_min_r"])
    mesh.flush()

    # 量一下实际尺寸 —— 参数对不对，先看数字
    minx = miny = minz = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in bpy.context.scene.objects:
        if obj.type == "MESH":
            if "Ground" in obj.name:        # 跳过地面，避免撑大包围盒
                continue
            obj.data.update()
            coords = obj.data.vertices
            n_vert += len(obj.data.vertices)
        elif obj.type == "CURVE":
            coords = [bp for sp in obj.data.splines for bp in sp.bezier_points]
        else:
            continue
        for v in coords:
            p = obj.matrix_world @ v.co
            minx = min(minx, p.x); maxx = max(maxx, p.x)
            miny = min(miny, p.y); maxy = max(maxy, p.y)
            minz = min(minz, p.z); maxz = max(maxz, p.z)

    n_curve = sum(1 for o in bpy.context.scene.objects if o.type == "CURVE")
    n_mesh = sum(1 for o in bpy.context.scene.objects if o.type == "MESH")
    print(f"[world_tree] objects: curve={n_curve} mesh={n_mesh} "
          f"total={n_curve + n_mesh} verts={n_vert} "
          f"platforms={len(platforms)} deco={deco}")
    print(f"[world_tree] size: h={maxz:.1f}m "
          f"span={maxx - minx:.1f} x {maxy - miny:.1f}m")

    span = max(maxx - minx, maxy - miny)
    setup_camera_lights(maxz, span)                  # 8. 相机灯光

    if render_path:
        render_preview(render_path)
        print(f"[world_tree] rendered {render_path}")

    if export_path:
        # 导出前删除相机/灯光，只保留树的几何（glb 只放模型）
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT"):
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(export_path), exist_ok=True)
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[world_tree] exported {export_path}")

    print(f"[world_tree] done in {time.time() - t0:.1f}s")


main()
