"""部落建筑生成器（tribal v1）—— Godot 4.7 部落建筑程序化建模。

设计语言（造型全部重写；只复用 game_tree / game_house 那套技术栈：
Inverted Hull 描边 + 批处理合并 + 种子驱动 + 纯 mesh 输出，无贴图无 UV）：

  1. 弯杆骨架      bent_pole / rib_path → 弧线杆件，交叉处 cord_wrap 缠绕绑扎，
                   杆头故意穿出结构 0.15~0.30 m
  2. 水平编织墙    woven_panel → 垂直木桩（间距 0.46 m）+ 柔条正弦横向摆动，
                   柔条在桩前 / 桩后真实交替穿过，形成可见起伏
  3. 层叠蒙皮板    surface_plate → 带厚度（1 cm）下垂板片，3~5 层自上而下重叠，
                   每层外移 2.8 cm、下沿错位、接缝成阶梯阴影
  4. 绑扎与压石    cord_wrap（螺旋缠绳）、hem_fringe（编织下摆 8~12 cm）、
                   press_stones（下摆压石 6~12 块）

四个变体（彼此轮廓可区分，30 m 外靠剪影即可识别）：
  dome  → 编壁棚屋    Ø3.7 圆形编织墙 + 外挑檐草束 + 3 层低矮草帽（顶角 131°）
  tipi  → 拱杆长屋    5.0×3.2 抛物线拱，6 根弯杆在屋脊交叉穿出，4 层板落地
  oval  → 半地下土屋  矮宽土丘 1.8 m，5 圈阶梯草皮层，下沉式门道
  chief → 仪式长屋    6.2×3.6 + 4 柱前伸门廊 + 脊端雕纹立柱 + 原木地梁

运行：
  blender --background --factory-startup --python game_house.py -- --variant dome 1 --render out.png
  blender --background --factory-startup --python game_house.py -- --variant tipi 102 --export out.glb
"""
import copy
import math
import os
import random
import sys
import colorsys
import time

import bpy
from mathutils import Matrix, Vector
from mathutils import noise as _nz


def _fbm(p, oct=3):
    """分形噪声（顶点色色彩噪声用），返回值约 [-1, 1]。"""
    v, amp, freq = 0.0, 0.5, 1.0
    for _ in range(oct):
        v += amp * _nz.noise(p * freq)
        amp *= 0.5
        freq *= 2.0
    return v
# ================================================================ 基础参数

BASE_PARAMS = dict(
    # 平面/高度（米）
    radius=1.72,          # 茅草穹顶底半径
    wall_r=1.62,          # 泥墙外圈半径
    wall_in=1.42,         # 泥墙内圈半径
    wall_h=0.52,          # 泥墙高度
    dome_z0=0.28,         # 茅草裙底边高度
    dome_h=2.18,          # 穹顶高度（z0 → 顶），矮胖圆穹
    dome_pow=0.80,        # （已改用 PROFILE_CTRL 钟形轮廓）
    # 钟形穹顶轮廓控制点 (t → 半径系数)：鼓裙 → 圆肩 → 收口
    profile_ctrl=((0.0, 1.00), (0.32, 1.03), (0.60, 0.82),
                  (0.82, 0.44), (1.0, 0.0)),
    # 茅草层：(附着 t, 束数, 沿坡面长度)，6 层交叠压茬；束宽按周长自适应
    courses=((0.06, 64, 0.68), (0.24, 60, 0.58), (0.42, 52, 0.56),
             (0.59, 40, 0.52), (0.74, 26, 0.46), (0.87, 14, 0.36),
             (0.94, 10, 0.28)),
    # 门洞（门朝 -Y）
    door_ang=-math.pi / 2,
    door_wall_half=0.30,  # 泥墙门洞半角
    door_roof_half=0.32,  # 茅草门洞半角（下段）
    door_top=1.55,        # 茅草门洞收尖顶高度
    door_w=0.92,          # 门帘底宽
    # 木骨
    n_arcs=6,             # 主拱杆数
    arc_r0=0.052, arc_r1=0.030,
    ring_r=0.034,
    # 茅草

    # 椽子出头
    n_rafters=13,
    # 覆盖顶端：t 上限（<1 时顶部留出烟道口，pole 继续伸出）
    cover_top=1.0,
    pole_tip_extra=0.0,    # 杆顶超出覆盖的高度（tipi 留烟道口用）
    # 布褶（周向 N 瓣的径向起伏；0 = 关闭）
    fold_n=0,
    fold_amp=0.0,
    # 描边
    outline_struct=0.012,
    outline_fine=0.006,
    jitter=0.020,         # 手工感顶点抖动
)
# ================================================================ 变体

VARIANTS = dict(
    dome=dict(
        label="圆顶茅棚",
        # 大地色系（暖调干草，去饱和）
        wood=(0.29, 0.20, 0.12),
        wood2=(0.36, 0.25, 0.14),
        thatch=(0.67, 0.53, 0.22),
        thatch2=(0.50, 0.37, 0.15),
        thatch3=(0.74, 0.62, 0.30),
        mud=(0.38, 0.29, 0.18),
        hide=(0.54, 0.38, 0.22),
        hide_patch=(0.27, 0.19, 0.12),
        bind=(0.43, 0.34, 0.20),
        bone=(0.82, 0.77, 0.66),
        interior=(0.190, 0.157, 0.116),
        type="dome",
        shape=dict(fold_n=10, fold_amp=0.030),
    ),
    tipi=dict(
        label="尖顶帐棚",
        # 兽皮/茅草覆面，更冷灰一点
        wood=(0.27, 0.19, 0.11),
        wood2=(0.34, 0.23, 0.13),
        thatch=(0.60, 0.50, 0.24),
        thatch2=(0.46, 0.36, 0.16),
        thatch3=(0.68, 0.57, 0.32),
        mud=(0.35, 0.27, 0.17),
        hide=(0.49, 0.37, 0.22),
        hide_patch=(0.26, 0.19, 0.12),
        bind=(0.40, 0.31, 0.18),
        bone=(0.80, 0.75, 0.64),
        interior=(0.185, 0.153, 0.113),
        type="tipi",
        shape=dict(
            radius=1.45, wall_r=1.35, wall_in=1.18, wall_h=0.30,
            dome_z0=0.18, dome_h=3.30,
            profile_ctrl=((0.0, 1.0), (1.0, 0.0)),   # 直锥
            cover_top=0.86, pole_tip_extra=0.28,
            fold_n=11, fold_amp=0.038,
            n_arcs=12, arc_r0=0.042, arc_r1=0.024,
            courses=((0.06, 56, 0.70), (0.24, 50, 0.66), (0.42, 44, 0.60),
                     (0.58, 36, 0.54), (0.72, 28, 0.48), (0.82, 18, 0.40)),
            door_top=1.45, door_w=0.78,
            n_rafters=0,
        ),
    ),
    oval=dict(
        label="椭圆长屋",
        wood=(0.30, 0.21, 0.13),
        wood2=(0.37, 0.26, 0.15),
        thatch=(0.64, 0.51, 0.21),
        thatch2=(0.48, 0.37, 0.16),
        thatch3=(0.72, 0.60, 0.30),
        mud=(0.39, 0.30, 0.19),
        hide=(0.52, 0.37, 0.21),
        hide_patch=(0.28, 0.20, 0.13),
        bind=(0.44, 0.34, 0.20),
        bone=(0.81, 0.76, 0.65),
        interior=(0.190, 0.157, 0.116),
        type="oval",
        shape=dict(
            oval_x=1.92, oval_y=1.20,   # 椭圆半长/短轴
            wall_h=0.48,
            barrel_h=1.65,              # 拱顶高度
            cover_top=1.0,
            n_arcs=14,
            door_w=0.90,
        ),
    ),
    chief=dict(
        label="酋长大屋",
        # 仪式感更强：偏红兽皮 + 深木
        wood=(0.26, 0.18, 0.11),
        wood2=(0.33, 0.23, 0.13),
        thatch=(0.62, 0.49, 0.21),
        thatch2=(0.46, 0.35, 0.15),
        thatch3=(0.70, 0.58, 0.28),
        mud=(0.36, 0.27, 0.17),
        hide=(0.455, 0.300, 0.205),
        hide_patch=(0.225, 0.165, 0.115),
        bind=(0.42, 0.32, 0.19),
        bone=(0.85, 0.80, 0.70),
        interior=(0.190, 0.157, 0.116),
        type="dome",
        shape=dict(
            radius=2.35, wall_r=2.20, wall_in=1.90, wall_h=0.62,
            dome_z0=0.30, dome_h=3.00,
            # 高穹顶：圆肩略收后拔高
            profile_ctrl=((0.0, 1.00), (0.30, 1.02), (0.58, 0.84),
                          (0.78, 0.50), (0.92, 0.22), (1.0, 0.0)),
            fold_n=12, fold_amp=0.034,
            courses=((0.05, 76, 0.82), (0.20, 70, 0.74), (0.36, 60, 0.68),
                     (0.50, 50, 0.60), (0.63, 38, 0.52), (0.76, 26, 0.44),
                     (0.88, 16, 0.34)),
            door_wall_half=0.36, door_roof_half=0.40,
            door_top=1.85, door_w=1.18,
            n_arcs=8, arc_r0=0.062, arc_r1=0.036, ring_r=0.044,
            n_rafters=17,
            outline_struct=0.014,
            chief=True,
        ),
    ),
)

PARAMS = BASE_PARAMS
# ================================================================ 材质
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


def make_mat(name, color, rough=0.85, emission=None, emission_strength=1.0,
             spec=0.3):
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


def build_materials(v):
    # 基色整体加深 13%：压低暗部基准，配合对比拉伸让亮部更突出
    dk = lambda c: tuple(x * 0.87 for x in c[:3])
    mats = dict(
        wood=make_mat("GH_Wood", dk(v["wood"]), 0.92, spec=0.12),
        wood2=make_mat("GH_Wood2", dk(v["wood2"]), 0.92, spec=0.12),
        thatch_base=make_mat("GH_ThatchBase", dk(v["thatch"]), 1.0, spec=0.05),
        thatch=make_mat("GH_Thatch", dk(v["thatch"]), 1.0, spec=0.05),
        thatch2=make_mat("GH_Thatch2", dk(v["thatch2"]), 1.0, spec=0.05),
        thatch3=make_mat("GH_Thatch3", dk(v["thatch3"]), 1.0, spec=0.05),
        mud=make_mat("GH_Mud", dk(v["mud"]), 1.0, spec=0.08),
        hide=make_mat("GH_Hide", dk(v["hide"]), 0.9, spec=0.1),
        hide_patch=make_mat("GH_HidePatch", dk(v["hide_patch"]), 0.95, spec=0.08),
        bind=make_mat("GH_Bind", dk(v["bind"]), 0.95, spec=0.1),
        bone=make_mat("GH_Bone", dk(v["bone"]), 0.7, spec=0.25),
        interior=make_mat("GH_Interior", dk(v["interior"]), 1.0, spec=0.0),
        ground=make_mat("GH_Ground", dk((0.36, 0.38, 0.25)), 0.95, spec=0.05),
    )
    for key, m in mats.items():
        m["vcol_noise"] = True
        _add_vcol_mul(m)
        _add_noise_bump(m, strength=0.45 if "Thatch" in key else 0.6)
    outline = make_mat("GH_Outline", (0.02, 0.02, 0.02, 1.0), rough=1.0,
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
    """同材质几何合并 + 顶点色写入（色彩噪声随 .glb 导出为 COLOR_0）。

    材质带 "vcol_noise" 自定义属性时，按顶点世界坐标写 ±15% 明暗噪声，
    并做亮部偏暖/暗部偏冷的色相分离（手绘风体积感）；否则写纯白。
    """
    def __init__(self):
        self.groups = {}

    def add(self, mat, verts, faces):
        g = self.groups.setdefault(mat.name, {"mat": mat, "verts": [],
                                              "faces": [], "colors": []})
        off = len(g["verts"])
        noisy = bool(mat.get("vcol_noise"))
        for v in verts:
            g["verts"].append(tuple(v))
            if noisy:
                n = _fbm(Vector(v) * 4.0)
                fac = 1.0 + n * 0.15
                g["colors"].append((fac + n * 0.04, fac,
                                    fac - n * 0.04, 1.0))
            else:
                g["colors"].append((1.0, 1.0, 1.0, 1.0))
        g["faces"].extend(tuple(i + off for i in f) for f in faces)

    def flush(self, smooth=True):
        objs = []
        for key, g in self.groups.items():
            mesh = bpy.data.meshes.new("GH_M_" + key)
            mesh.from_pydata(g["verts"], [], g["faces"])
            mesh.update()
            if smooth:
                for poly in mesh.polygons:
                    poly.use_smooth = True
            ca = mesh.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
            for i, c in enumerate(g["colors"]):
                ca.data[i].color = c
            mesh.materials.append(g["mat"])
            obj = bpy.data.objects.new("GH_M_" + key, mesh)
            bpy.context.scene.collection.objects.link(obj)
            objs.append(obj)
        self.groups.clear()
        return objs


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
    mesh.materials.append(mesh_obj.data.materials[0] if mesh_obj.data.materials else None)
    mesh.materials.append(outline_mat)
    for i in range(len(faces), len(all_faces)):
        mesh.polygons[i].material_index = 1
        mesh.polygons[i].use_smooth = True

    old = mesh_obj.data
    mesh_obj.data = mesh
    if old.users == 0:
        bpy.data.meshes.remove(old)
    return mesh_obj
# ================================================================ 基础几何

def sphere_geo(lat=3, lon=6):
    """极点用三角面收口的低模球。面绕序必须朝外。

    EEVEE 会自动翻转背面法线，绕序朝内也看不出异常；但 Inverted Hull
    沿 bmesh 顶点法线外扩，绕序朝内会让描边壳缩进体内、描边彻底失效。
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
            c = (i + 1) * lon + j
            d = (i + 1) * lon + (j + 1) % lon
            if i == 0:
                faces.append((a, c, d))
            elif i == lat - 1:
                faces.append((a, d, b))
            else:
                faces.append((a, c, d, b))
    return verts, faces


def cone_geo(sides=5):
    """底半径1、高2（z∈[-1,1]）的圆锥，底面朝 -Z。"""
    verts, faces = [], []
    tip = len(verts); verts.append((0, 0, 1))
    base0 = len(verts)
    for j in range(sides):
        a = 2.0 * math.pi * j / sides
        verts.append((math.cos(a), math.sin(a), -1.0))
    for j in range(sides):
        faces.append((tip, base0 + j, base0 + (j + 1) % sides))
    center = len(verts); verts.append((0, 0, -1.0))
    for j in range(sides):
        faces.append((center, base0 + (j + 1) % sides, base0 + j))
    return verts, faces


_SPHERE = sphere_geo()
_CONE = cone_geo()


def xform_geo(geo, loc=(0, 0, 0), scale=(1, 1, 1), rz=0.0, tilt=0.0, tlt_axis='X'):
    """单位几何 → 世界坐标顶点（先绕指定轴倾，再绕 Z 方位）。"""
    verts, faces = geo
    c, s = math.cos(rz), math.sin(rz)
    ct, st = math.cos(tilt), math.sin(tilt)
    out = []
    for x, y, z in verts:
        if tilt:
            if tlt_axis == 'X':
                y, z = y * ct - z * st, y * st + z * ct
            else:
                x, z = x * ct + z * st, -x * st + z * ct
        x *= scale[0]; y *= scale[1]; z *= scale[2]
        if rz:
            x, y = x * c - y * s, x * s + y * c
        out.append((x + loc[0], y + loc[1], z + loc[2]))
    return out, faces
# ================================================================ 管道（平行移动标架）

def _transported_frames(tangents, ref):
    frames = []
    n0 = ref.cross(tangents[0])
    if n0.length < 1e-4:
        n0 = Vector((1.0, 0.0, 0.0)).cross(tangents[0])
    n0.normalize()
    prev_n, prev_t = n0, tangents[0]
    for t in tangents:
        axis = prev_t.cross(t)
        if axis.length > 1e-6:
            ang = prev_t.angle(t)
            rot = Matrix.Rotation(ang, 4, axis.normalized())
            prev_n = (rot @ prev_n).normalized()
        b = t.cross(prev_n).normalized()
        frames.append((prev_n.copy(), b))
        prev_t = t
    return frames


def tube_path(points, r0, r1, sides=6, ref=None, caps=True):
    """沿折线的变半径圆管（世界坐标直接生成）。"""
    pts = [Vector(p) for p in points]
    n = len(pts)
    tangents = []
    for i in range(n):
        if i == 0:
            d = pts[1] - pts[0]
        elif i == n - 1:
            d = pts[n - 1] - pts[n - 2]
        else:
            d = pts[i + 1] - pts[i - 1]
        tangents.append(d.normalized())
    if ref is None:
        ref = Vector((0.0, 0.0, 1.0))
    frames = _transported_frames(tangents, ref)

    verts, ring_idx = [], []
    for i, (p, (nv, bv)) in enumerate(zip(pts, frames)):
        u = i / max(1, n - 1)
        r = r0 + (r1 - r0) * u
        ring = []
        for k in range(sides):
            a = 2.0 * math.pi * k / sides
            ring.append(len(verts))
            verts.append(tuple(p + nv * (math.cos(a) * r) + bv * (math.sin(a) * r)))
        ring_idx.append(ring)

    faces = []
    for i in range(n - 1):
        r0x, r1x = ring_idx[i], ring_idx[i + 1]
        for k in range(sides):
            a, b = r0x[k], r0x[(k + 1) % sides]
            c, d = r1x[(k + 1) % sides], r1x[k]
            faces.append((a, b, c, d))
    if caps:
        c0 = len(verts); verts.append(tuple(pts[0]))
        c1 = len(verts); verts.append(tuple(pts[-1]))
        for k in range(sides):
            faces.append((c0, ring_idx[0][(k + 1) % sides], ring_idx[0][k]))
            faces.append((c1, ring_idx[-1][k], ring_idx[-1][(k + 1) % sides]))
    return verts, faces


def arc_points(p0, ctrl, p1, n=14, proud=0.0):
    """二次贝塞尔；proud=各点沿水平径向再外扩（让木骨坐在茅草外）。"""
    p0, ctrl, p1 = Vector(p0), Vector(ctrl), Vector(p1)
    out = []
    for i in range(n + 1):
        t = i / n
        p = (p0 * (1 - t) ** 2 + ctrl * 2 * (1 - t) * t + p1 * t ** 2)
        if proud:
            rad = Vector((p.x, p.y, 0.0))
            if rad.length > 1e-4:
                p += rad.normalized() * proud
        out.append(tuple(p))
    return out
# ================================================================
# 造型参数（旧 BASE_PARAMS / VARIANTS 的 shape 全部废弃，只沿用 VARIANTS 的配色）
# ================================================================

def _v(*a, **k):
    return a, k


DOOR = -math.pi / 2.0

P_DOME = dict(
    kind="dome", door_ang=DOOR,
    outline_struct=0.012, outline_fine=0.006,
    # 编织墙
    wall_r=1.86, wall_h=1.10, wall_seg=26,
    stake_step=0.46, stake_r=0.032, weaver_r=0.018, back_off=0.078,
    weaver_z=(0.20, 0.48, 0.76, 1.02), door_half=0.235,
    # 檐口
    eave_r=2.10, eave_z=0.995, eave_n=14,
    # 草帽
    hat_r=2.02, hat_z0=1.12, hat_h=0.92, hat_top_r=0.19,
    hat_n=9, hat_nv=2, plate_thick=0.010,
    hat_courses=((0.00, 0.46), (0.30, 0.76), (0.60, 0.906)),
)

P_TIPI = dict(
    kind="tipi", door_ang=DOOR,
    outline_struct=0.012, outline_fine=0.006,
    hx=2.50, hy=1.60, hy_out=1.80, ridge_z=2.38,
    roof_over=0.12, bay_w=0.62, door_top=1.56, door_recess=0.35,
    roof_nv=3, roof_thick=0.011, plate_off0=0.026, plate_off_step=0.028,
    roof_boards=2, rib_x=(-0.80, -1.65, -2.45, 2.45, 1.65, 0.80),
    rib_off=0.135, rib_r0=0.055, rib_r1=0.028, tip_across=0.25, tip_lift=0.22,
    purlin_s=(0.30, 0.62), ridge_r=0.055,
    gable_step=0.46, gable_weaver=(0.24, 0.58, 0.94, 1.30),
    courses=((0.00, 0.34, "thatch3"), (0.30, 0.64, "thatch2"),
             (0.58, 0.88, "thatch"), (0.80, 1.00, "hide")),
    n_stones=9, hem_drop=(0.11, 0.155),
    door_x=0.66, door_y=-1.50, door_ceil=1.16, door_open_y=-1.30,
)

P_OVAL = dict(
    kind="oval", door_ang=DOOR,
    outline_struct=0.012, outline_fine=0.006,
    rx=2.30, ry=1.70, top_z=1.78,
    tiers=((0.00, 0.34, 1.000), (0.34, 0.66, 0.935), (0.66, 0.97, 0.870),
           (0.97, 1.26, 0.805), (1.26, 1.52, 0.740)),
    tier_na=40, tier_nv=2, lip_drop=0.055,
    cap_top_r=0.21, cap_nv=4,
    smoke_r=0.175, smoke_z0=1.25,
    door_w=0.40, door_h=1.05, door_deep=0.62,
    pit=(-0.70, 0.70, -1.98, -1.52, -0.16),
    wall_top=0.32,
)

P_CHIEF = dict(
    kind="chief", door_ang=DOOR,
    outline_struct=0.015, outline_fine=0.006,
    hx=3.10, hy=1.80, hy_out=1.95, ridge_z=2.75,
    roof_over=0.14, bay_w=0.86, door_top=1.66, door_recess=0.62,
    roof_nv=3, roof_thick=0.012, plate_off0=0.030, plate_off_step=0.030,
    roof_boards=2, rib_x=(-1.00, -2.05, -2.95, 2.95, 2.05, 1.00),
    rib_off=0.145, rib_r0=0.062, rib_r1=0.032, tip_across=0.28, tip_lift=0.26,
    purlin_s=(0.30, 0.62), ridge_r=0.062,
    gable_step=0.46, gable_weaver=(0.26, 0.62, 1.00, 1.40),
    courses=((0.00, 0.34, "thatch2"), (0.30, 0.64, "hide"),
             (0.58, 0.88, "thatch2"), (0.80, 1.00, "hide_patch")),
    n_stones=10, hem_drop=(0.11, 0.155),
    door_x=0.78, door_y=-1.42, door_ceil=1.30, door_open_y=-1.18,
    porch_y=-2.12, porch_z=1.74, porch_posts=(-1.70, -0.58, 0.58, 1.70),
    porch_w=1.86, canopy_y0=-1.02, canopy_z0=1.78, totem_x=3.22, totem_top=3.95,
)

PARAMS = {"dome": P_DOME, "tipi": P_TIPI, "oval": P_OVAL, "chief": P_CHIEF}
# ================================================================
# 新语汇原语：弯杆 / 编织 / 层叠板 / 绑扎 / 压石
# ================================================================

TAU = math.pi * 2.0


def angdiff(a, center):
    return (a - center + math.pi) % TAU - math.pi


def rr(rng, lo, hi):
    return rng.uniform(lo, hi)


def v3(x, y, z):
    return Vector((x, y, z))


def clip_faces(verts, faces, box):
    """剔除面心落在 box=(x0,x1,y0,y1,z0,z1) 内的三角/四边形。"""
    if not box:
        return faces
    x0, x1, y0, y1, z0, z1 = box
    out = []
    for f in faces:
        cx = cy = cz = 0.0
        for i in f:
            v = verts[i]
            cx += v[0]
            cy += v[1]
            cz += v[2]
        k = float(len(f))
        cx /= k
        cy /= k
        cz /= k
        if (x0 <= cx <= x1) and (y0 <= cy <= y1) and (z0 <= cz <= z1):
            continue
        out.append(f)
    return out


def tube(mesh, mat, pts, r0, r1=None, sides=5, ref=None, caps=True):
    if len(pts) < 2:
        return
    vv, ff = tube_path(pts, r0, r0 if r1 is None else r1, sides=sides,
                       ref=ref, caps=caps)
    mesh.add(mat, vv, ff)


def two_sided(mesh, mat, verts, faces, back=0.004):
    """薄片：正反两套面都发（背面整块后退 back，避免重合面 z-fight）。"""
    n = Vector((0.0, 0.0, 0.0))
    for f in faces:
        a = Vector(verts[f[0]])
        b = Vector(verts[f[1]])
        c = Vector(verts[f[2]])
        nn = (b - a).cross(c - a)
        if nn.length > 1e-9:
            n += nn.normalized()
    if n.length < 1e-6:
        n = Vector((0.0, 0.0, 1.0))
    n.normalize()
    vv = list(verts)
    k = len(verts)
    vv += [tuple(Vector(p) - n * back) for p in verts]
    allf = list(faces)
    allf += [tuple(k + i for i in reversed(f)) for f in faces]
    mesh.add(mat, vv, allf)


def ring_tube(mesh, mat, r, z, tube_r, n=24, center=(0.0, 0.0), sides=4):
    pts = []
    for i in range(n):
        a = TAU * i / n
        pts.append((center[0] + r * math.cos(a), center[1] + r * math.sin(a), z))
    pts.append(pts[0])
    pts.append(pts[1])
    tube(mesh, mat, pts, tube_r, tube_r, sides=sides)


def cyl_wall(mesh, mat, r, z0, z1, sides=20, inward=True, cx=0.0, cy=0.0, ry=None):
    ry = r if ry is None else ry
    verts = []
    for i in range(sides):
        a = TAU * i / sides
        verts.append((cx + r * math.cos(a), cy + ry * math.sin(a), z0))
        verts.append((cx + r * math.cos(a), cy + ry * math.sin(a), z1))
    faces = []
    for i in range(sides):
        j = (i + 1) % sides
        f = (i * 2, j * 2, j * 2 + 1, i * 2 + 1)
        faces.append(f if inward else tuple(reversed(f)))
    mesh.add(mat, verts, faces)


def disc(mesh, mat, r, z, sides=20, cx=0.0, cy=0.0, up=True, ry=None):
    ry = r if ry is None else ry
    verts = [(cx, cy, z)]
    for i in range(sides):
        a = TAU * i / sides
        verts.append((cx + r * math.cos(a), cy + ry * math.sin(a), z))
    faces = []
    for i in range(sides):
        j = (i + 1) % sides
        faces.append((0, 1 + i, 1 + j) if up else (0, 1 + j, 1 + i))
    mesh.add(mat, verts, faces)


# ---------------------------------------------------------------- 绑扎（要素 4）

def cord_wrap(mesh, mat, center, axis, r, turns=2.4, cord_r=0.010, phase=0.0,
              sides=4):
    ax = Vector(axis).normalized()
    ref = Vector((1.0, 0.0, 0.0)) if abs(ax.x) < 0.85 else Vector((0.0, 1.0, 0.0))
    u = ax.cross(ref).normalized()
    w = ax.cross(u).normalized()
    n = max(8, int(turns * 4) + 2)
    span = turns * cord_r * 2.5
    c = Vector(center)
    pts = []
    for i in range(n):
        t = i / (n - 1.0)
        a = phase + turns * TAU * t
        pts.append(tuple(c + ax * ((t - 0.5) * span)
                         + (u * math.cos(a) + w * math.sin(a)) * (r + cord_r * 0.5)))
    tube(mesh, mat, pts, cord_r, cord_r, sides=sides, ref=ax)


# ---------------------------------------------------------------- 带厚度板片（要素 3）

def plate_geo(grid, norms, thick=0.010, closed_u=False, side_rims=True,
              top_rim=False):
    nv = len(grid) - 1
    nu = len(grid[0]) - 1
    verts = []
    oi = [[0] * (nu + 1) for _ in range(nv + 1)]
    ii = [[0] * (nu + 1) for _ in range(nv + 1)]
    for v in range(nv + 1):
        for u in range(nu + 1):
            oi[v][u] = len(verts)
            verts.append(tuple(grid[v][u]))
    for v in range(nv + 1):
        for u in range(nu + 1):
            p = Vector(grid[v][u])
            nrm = Vector(norms[v][u])
            ii[v][u] = len(verts)
            verts.append(tuple(p - nrm * thick))
    faces = []
    for v in range(nv):
        for u in range(nu):
            faces.append((oi[v][u], oi[v + 1][u], oi[v + 1][u + 1], oi[v][u + 1]))
            faces.append((ii[v][u], ii[v][u + 1], ii[v + 1][u + 1], ii[v + 1][u]))
    for u in range(nu):                                   # 下沿（板口厚度）
        faces.append((oi[nv][u], ii[nv][u], ii[nv][u + 1], oi[nv][u + 1]))
    if top_rim:
        for u in range(nu):
            faces.append((oi[0][u], oi[0][u + 1], ii[0][u + 1], ii[0][u]))
    if side_rims and not closed_u:
        for v in range(nv):
            faces.append((oi[v][0], ii[v][0], ii[v + 1][0], oi[v + 1][0]))
            faces.append((oi[v][nu], oi[v + 1][nu], ii[v + 1][nu], ii[v][nu]))
    return verts, faces


def surface_plate(mesh, mat, grid, norms, thick=0.010, closed_u=False,
                  side_rims=True, top_rim=False, clip=None):
    verts, faces = plate_geo(grid, norms, thick=thick, closed_u=closed_u,
                             side_rims=side_rims, top_rim=top_rim)
    faces = clip_faces(verts, faces, clip)
    mesh.add(mat, verts, faces)
    return [tuple(p) for p in grid[-1]]


# ---------------------------------------------------------------- 编织墙（要素 2）

def _cum_len(samples):
    cum = [0.0]
    for i in range(1, len(samples)):
        cum.append(cum[-1] + (samples[i][0] - samples[i - 1][0]).length)
    return cum


def _sample_at(samples, cum, s, total):
    s = max(0.0, min(total, s))
    lo, hi = 0, len(cum) - 1
    while lo < hi - 1:
        mid = (lo + hi) // 2
        if cum[mid] <= s:
            lo = mid
        else:
            hi = mid
    span = cum[hi] - cum[lo]
    f = 0.0 if span < 1e-9 else (s - cum[lo]) / span
    p = samples[lo][0].lerp(samples[hi][0], f)
    n = samples[lo][1].lerp(samples[hi][1], f)
    if n.length < 1e-6:
        n = Vector((0, 0, 1))
    return p, n.normalized(), s / total


def woven_panel(mesh, mats, samples, top_fn, weaver_z, base_z=0.0,
                stake_step=0.46, stake_r=0.032, weaver_r=0.018, amp=None,
                mat_stake="wood", mat_weave="bind", mat_back="thatch2",
                back_off=0.078, rng=None, arch_weaver=(), top_poke=0.055,
                lean=0.02, back_thick=0.02, weaver_sides=5, stake_sides=5):
    """水平编织墙：立桩 + 柔条在桩前/桩后正弦交替穿过。"""
    rng = rng or random.Random(0)
    amp = (stake_r + weaver_r * 0.9) if amp is None else amp
    cum = _cum_len(samples)
    total = cum[-1]
    if total < 0.15:
        return
    # 背板（衬里，让编织枝有实体可依，同时挡光）
    if mat_back:
        step = max(1, len(samples) // 14)
        cols = list(range(0, len(samples), step))
        if cols[-1] != len(samples) - 1:
            cols.append(len(samples) - 1)
        grid, norms = [], []
        for iv in range(3):
            row, nrow = [], []
            for ci in cols:
                pp = samples[ci][0] - samples[ci][1] * back_off
                u = ci / float(len(samples) - 1)
                zz = base_z + (top_fn(u) - base_z) * (iv / 2.0)
                row.append(v3(pp.x, pp.y, zz))
                nrow.append(samples[ci][1])
            grid.append(row)
            norms.append(nrow)
        surface_plate(mesh, mats[mat_back], grid, norms, thick=back_thick,
                      top_rim=False)
    # 立桩
    nst = max(2, int(round(total / stake_step)))
    h = total / nst
    for k in range(nst):
        s = h * (k + 0.5)
        pp, nn, u = _sample_at(samples, cum, s, total)
        zt = top_fn(u)
        if zt - base_z < 0.12:
            continue
        jl = rr(rng, 0.0, lean)
        a = pp + nn * jl
        b = pp + nn * (jl * 0.5)
        pts = [(a.x, a.y, base_z),
               (b.x, b.y, base_z + (zt - base_z) * 0.55 + rr(rng, -0.02, 0.02)),
               (b.x + nn.x * 0.008, b.y + nn.y * 0.008, zt + top_poke)]
        tube(mesh, mats[mat_stake], pts, stake_r * rr(rng, 0.9, 1.1),
             stake_r * 0.82, sides=stake_sides)
    # 柔条：折线在桩位交替取 ±amp（在桩前/桩后真实穿过）
    def emit(run):
        if len(run) >= 2:
            tube(mesh, mats[mat_weave], run, weaver_r, weaver_r,
                 sides=weaver_sides)

    for wi, zw in enumerate(weaver_z):
        run = []
        for k in range(nst):
            s = h * (k + 0.5)
            pp, nn, u = _sample_at(samples, cum, s, total)
            if top_fn(u) < zw + weaver_r * 3.0:
                emit(run)
                run = []
                continue
            off = amp if ((k + wi) % 2 == 0) else -amp
            run.append((pp.x + nn.x * off, pp.y + nn.y * off, zw))
        emit(run)
    for wi, dz in enumerate(arch_weaver):
        run = []
        for k in range(nst):
            s = h * (k + 0.5)
            pp, nn, u = _sample_at(samples, cum, s, total)
            zz = top_fn(u) - dz
            if zz < base_z + 0.08:
                emit(run)
                run = []
                continue
            off = amp if ((k + wi) % 2 == 0) else -amp
            run.append((pp.x + nn.x * off, pp.y + nn.y * off, zz))
        emit(run)


# ---------------------------------------------------------------- 下摆 & 压石（要素 4）

def hem_fringe(mesh, mats, rng, pts, normals, count, drop=(0.09, 0.12),
               width=0.05, mat="thatch2", two=True):
    if not pts:
        return
    n = len(pts)
    for i in range(count):
        j = int(n * i / count)
        p = Vector(pts[j])
        nr = Vector(normals[j]).normalized()
        tg = nr.cross(Vector((0, 0, 1)))
        if tg.length < 1e-6:
            tg = Vector((1, 0, 0))
        tg.normalize()
        dp = rr(rng, drop[0], drop[1])
        w = width * rr(rng, 0.7, 1.3)
        a = p - tg * w
        b = p + tg * w
        c = p + nr * rr(rng, 0.012, 0.03)
        verts = [(a.x, a.y, a.z), (c.x, c.y, c.z), (b.x, b.y, b.z)]
        a2 = p + (a - p) * 0.80 + Vector((0.0, 0.0, -dp))
        b2 = p + (b - p) * 0.80 + Vector((0.0, 0.0, -dp))
        c2 = c + nr * 0.008 + Vector((0.0, 0.0, -dp * 1.12))
        verts += [tuple(a2), tuple(c2), tuple(b2)]
        faces = [(0, 1, 4, 3), (1, 2, 5, 4)]
        if two:
            two_sided(mesh, mats[mat], verts, faces)
        else:
            mesh.add(mats[mat], verts, faces)


def hem_skirt(mesh, mats, rng, pts, normals, teeth, drop=(0.09, 0.14),
              flare=0.035, mat="thatch3", two=True):
    """草束下摆：沿边一圈锯齿三角，读出编织垂坠。"""
    n = len(pts)
    if n < 2 or teeth < 2:
        return
    for i in range(teeth):
        j = int(n * i / float(teeth))
        k = int(n * (i + 1) / float(teeth))
        if k >= n:
            k = n - 1
        if k <= j:
            continue
        a = Vector(pts[j])
        b = Vector(pts[k])
        nr = (Vector(normals[j]) + Vector(normals[k])) * 0.5
        if nr.length < 1e-6:
            nr = Vector((0.0, 1.0, 0.0))
        nr.normalize()
        dp = rr(rng, drop[0], drop[1])
        tip = (a + b) * 0.5 + nr * flare + Vector((0.0, 0.0, -dp))
        vv = [tuple(a), tuple(b), tuple(tip)]
        if two:
            two_sided(mesh, mats[mat], vv, [(0, 1, 2)])
        else:
            mesh.add(mats[mat], vv, [(0, 1, 2)])


def press_stones(mesh, mats, rng, pts, normals, count, sx=0.115, sy=0.10,
                 sz=0.055, mat="mud"):
    if not pts:
        return
    n = len(pts)
    for i in range(count):
        j = int(n * (i + 0.5) / count) % n
        p = Vector(pts[j])
        nr = Vector(normals[j]).normalized()
        k = rr(rng, 0.72, 1.35)
        loc = p + nr * rr(rng, 0.02, 0.07)
        loc.z = sz * k * 0.55
        scl = (sx * k, sy * rr(rng, 0.75, 1.2), sz * k)
        vs, fs = xform_geo(sphere_geo(3, 6), tuple(loc), scl, rr(rng, 0, TAU),
                           rr(rng, -0.25, 0.25), 'X')
        mesh.add(mats[mat], vs, fs)


# ---------------------------------------------------------------- 屋面（拱杆长屋）

def roof_pt(x, side, s, rz, hy):
    s = max(0.0, min(1.0, s))
    y = side * hy * s
    z = rz * (1.0 - s * s)
    ds = 1e-3
    s2 = min(1.0, s + ds)
    if s2 - s < 1e-12:          # 板脚落在 s=1 的地面线上：改用后向差分
        s, s2 = 1.0 - ds, 1.0
        z = rz * (1.0 - s * s)
        y = side * hy * s
        z2 = rz * (1.0 - s2 * s2)
    else:
        z2 = rz * (1.0 - s2 * s2)
    dzdy = (z2 - z) / ((s2 - s) * hy)
    n = Vector((0.0, -dzdy * side, 1.0))
    n.normalize()
    return Vector((x, y, z)), n


def roof_s_at(z, rz):
    v = 1.0 - z / rz
    return math.sqrt(max(0.0, min(1.0, v)))


def _boards(a, b, maxw=1.34, gap=0.030):
    n = max(1, int(round((b - a) / maxw)))
    out = []
    for i in range(n):
        aa = a + (b - a) * i / n
        bb = a + (b - a) * (i + 1) / n
        if i:
            aa += gap * 0.5
        if i < n - 1:
            bb -= gap * 0.5
        out.append((aa, bb))
    return out


def roof_rib_pts(p, x, side, n=15):
    rz = p["ridge_z"]
    hy = p["hy_out"]
    base = p["rib_off"]
    at_ridge = 0.072
    pts = []
    xo = 0.018 * side
    for i in range(n + 1):
        s = 0.996 * (1.0 - i / float(n))
        pt, nr = roof_pt(x + xo, side, s, rz, hy)
        off = at_ridge + (base - at_ridge) * min(1.0, s / 0.32)
        pts.append(pt + nr * off)
    for f, lift in ((0.36, 0.10), (0.72, 0.18), (1.0, p["tip_lift"])):
        pt, nr = roof_pt(x + xo, -side, p["tip_across"] / hy * f, rz, hy)
        pts.append(pt + nr * (at_ridge + 0.02) + Vector((0.0, 0.0, lift)))
    return pts
# ================================================================
# 共用构件：山墙编织片 / 门斗 / 门框 / 卷帘 / 雕纹柱 / 烟孔 / 地梁 / 褶皮
# ================================================================

def gable_wall(mesh, mats, rng, x, sign, hy, ridge_z, mat_plate="thatch2",
               mat_stake="wood", mat_weave="bind", sample_n=13,
               base_z=-0.02, weaver_fracs=(0.17, 0.40, 0.63, 0.86),
               stake_step=0.44):
    """拱形山墙编织片：竖直平面 x=sign*hx，高度按屋面抛物线收顶。"""
    samples = []
    for i in range(sample_n + 1):
        s = -1.0 + 2.0 * i / sample_n
        y = hy * s
        samples.append((v3(x, y, base_z), v3(sign, 0.0, 0.0)))

    def top_fn(u):
        s = abs(-1.0 + 2.0 * u)
        return ridge_z * (1.0 - s * s)

    woven_panel(mesh, mats, samples, top_fn, (), base_z, stake_step=stake_step,
                stake_r=0.030, weaver_r=0.017, amp=0.046,
                mat_stake=mat_stake, mat_weave=mat_weave, mat_back=mat_plate,
                back_off=0.070, rng=rng, arch_weaver=(), top_poke=0.045,
                weaver_sides=4)
    top = ridge_z
    for f in weaver_fracs:
        z = top * f
        u = 0.5 - 0.5 * math.sqrt(max(0.0, 1.0 - z / top))
        hw = hy * (1.0 - 2.0 * u)
        if hw <= 0.15:
            continue
        pts = []
        n = 9
        for i in range(n + 1):
            uu = u + (1.0 - 2.0 * u) * i / n
            ss = -1.0 + 2.0 * uu
            off = 0.046 * math.sin(math.pi * (uu * 2.0 * hy) / 0.44)
            pts.append((x + sign * off, hy * ss, z))
        tube(mesh, mats[mat_weave], pts, 0.017, 0.017, sides=4)


def door_recess(mesh, mats, rng, half_w, y_face, y_door, z0, z1,
                mat_wall="mud", mat_in="interior", mat_floor="mud",
                mat_post="wood", post_r=0.052, tunnel_wall=True):
    """门斗：两侧壁 + 门楣底 + 地坎 + 尽头暗面 + 双柱门框。"""
    inward = -1.0 if y_face > 0 else 1.0
    y0, y1 = (y_face, y_door) if inward < 0 else (y_door, y_face)
    # 侧壁
    for s in (-1.0, 1.0):
        x = s * half_w
        vv = [(x, y_face, z0), (x, y_door, z0), (x, y_door, z1), (x, y_face, z1)]
        mesh.add(mats[mat_wall], vv, [(0, 1, 2, 3)])
    # 门楣下沿（顶）
    vv = [(-half_w, y_face, z1), (half_w, y_face, z1),
          (half_w, y_door, z1), (-half_w, y_door, z1)]
    mesh.add(mats[mat_wall], vv, [(0, 3, 2, 1)])
    # 地坎
    vv = [(-half_w, y_face, z0), (-half_w, y_door, z0),
          (half_w, y_door, z0), (half_w, y_face, z0)]
    mesh.add(mats[mat_floor], vv, [(0, 1, 2, 3) if inward > 0 else (0, 3, 2, 1)])
    # 尽头暗面
    vv = [(-half_w, y_door, z0), (half_w, y_door, z0),
          (half_w, y_door, z1), (-half_w, y_door, z1)]
    mesh.add(mats[mat_in], vv, [(0, 1, 2, 3) if inward < 0 else (0, 3, 2, 1)])
    # 双柱门框 + 门楣
    for s in (-1.0, 1.0):
        x = s * (half_w - post_r * 0.6)
        tube(mesh, mats[mat_post],
             [(x, y_face + inward * 0.02, z0), (x, y_face + inward * 0.02, z1 + 0.04)],
             post_r, post_r * 0.92, sides=6)
        cord_wrap(mesh, mats["bind"], (x, y_face + inward * 0.02, z1 - 0.10),
                  (1, 0, 0), post_r * 1.25, turns=2.0, cord_r=0.009)
    tube(mesh, mats[mat_post],
         [(-half_w - 0.06, y_face + inward * 0.03, z1 + 0.02),
          (half_w + 0.06, y_face + inward * 0.03, z1 + 0.02)],
         post_r * 0.9, post_r * 0.9, sides=6)


def curtain_roll(mesh, mats, rng, x0, x1, y, z, r=0.072, mat="hide_patch"):
    """卷起的兽皮门帘：横卷 + 绑绳 + 两端垂穗。"""
    tube(mesh, mats[mat], [(x0, y, z), (x1, y, z)], r, r * 0.82, sides=7)
    for f in (0.22, 0.78):
        x = x0 + (x1 - x0) * f
        cord_wrap(mesh, mats["bind"], (x, y, z), (0, 1, 0), r * 1.1,
                  turns=1.8, cord_r=0.008)
        for s in (-1.0, 1.0):
            w = 0.020 * s
            vv = [(x + w, y, z), (x + w * 1.6, y + 0.004, z - 0.15),
                  (x - w * 0.4, y + 0.006, z - 0.155)]
            two_sided(mesh, mats[mat], vv, [(0, 1, 2)])


def totem(mesh, mats, rng, cx, cy, z0, z1, mat="wood2", sides=7):
    """雕纹立柱：从地面竖起的层叠几何段落 + 刻痕环 + 顶部杆头穿出 + 骨饰。"""
    h = z1 - z0
    tube(mesh, mats[mat], [(cx, cy, z0), (cx, cy, z1 - 0.34)],
         0.090, 0.056, sides=sides)
    # 底部埋石压紧
    vs, fs = xform_geo(sphere_geo(3, 5), (cx, cy, z0 + 0.02),
                       (0.20, 0.20, 0.085), 0.5, 0.0, 'X')
    mesh.add(mats["mud"], vs, fs)
    for k, f in enumerate((0.26, 0.45, 0.63)):
        zz = z0 + h * f
        w = 0.185 - k * 0.020
        hh = 0.190 - k * 0.014
        vs = [(cx - w, cy - w, zz), (cx + w, cy - w, zz),
              (cx + w, cy + w, zz), (cx - w, cy + w, zz),
              (cx - w, cy - w, zz + hh), (cx + w, cy - w, zz + hh),
              (cx + w, cy + w, zz + hh), (cx - w, cy + w, zz + hh)]
        fs = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5),
              (2, 3, 7, 6), (3, 0, 4, 7)]
        mesh.add(mats["wood"], vs, fs)
        for zr in (zz - 0.018, zz + hh + 0.018):
            ring_tube(mesh, mats["bind"], w * 1.14, zr, 0.013, n=8,
                      center=(cx, cy))
        cord_wrap(mesh, mats["bind"], (cx, cy, zz + hh * 0.5), (0, 0, 1),
                  w * 1.16, turns=2.4, cord_r=0.0095)
    # 顶部：交叉挑杆 + 雕头
    for s in (-1.0, 1.0):
        tube(mesh, mats[mat],
             [(cx, cy, z1 - 0.30), (cx + s * 0.32, cy, z1 - 0.02)],
             0.030, 0.018, sides=4)
        cord_wrap(mesh, mats["bind"], (cx + s * 0.17, cy, z1 - 0.17),
                  (1, 0, 0), 0.032, turns=2.0, cord_r=0.008)
    tube(mesh, mats[mat], [(cx, cy, z1 - 0.42), (cx, cy, z1 - 0.10)],
         0.048, 0.040, sides=6)
    vs, fs = xform_geo(cone_geo(5), (cx, cy, z1 - 0.06),
                       (0.072, 0.072, 0.20), 0.35, 0.0, 'X')
    mesh.add(mats[mat], vs, fs)
    # 骨环（少见材质，做一个仪式标记）
    ring_tube(mesh, mats["bone"], 0.062, z0 + h * 0.86, 0.013, n=8,
              center=(cx, cy))
    # 立柱与脊端之间的斜撑（同一根原木语言）
    for s in (-1.0, 1.0):
        vv = [(cx, cy, z0 + h * 0.64), (cx + s * 0.26, cy, z0 + h * 0.80),
              (cx + s * 0.22, cy, z0 + h * 0.87), (cx, cy, z0 + h * 0.75)]
        two_sided(mesh, mats["hide_patch"], vv, [(0, 1, 2, 3)])


def smoke_ring(mesh, mats, r, z, tube_r, shaft_h, mat_ring="wood",
               mat_in="interior", n=16):
    ring_tube(mesh, mats[mat_ring], r, z, tube_r, n=n)
    for i in range(4):
        a = TAU * i / 4.0 + 0.3
        tube(mesh, mats[mat_ring],
             [(r * math.cos(a) * 0.99, r * math.sin(a) * 0.99, z - 0.02),
              (r * 0.86 * math.cos(a), r * 0.86 * math.sin(a), z + 0.10)],
             tube_r * 0.55, tube_r * 0.4, sides=4)
    cyl_wall(mesh, mats[mat_in], r * 0.85, z - shaft_h, z + 0.02, sides=n,
             inward=True)
    disc(mesh, mats[mat_in], r * 0.85, z - shaft_h + 0.02, sides=n, up=False)


def deck_beams(mesh, mats, rng, hx, hy, z, beam_r=0.072, over=0.22, n_cross=3):
    """基座原木地梁：两长边 + 两端 + 交叉短梁 + 角部绑扎。"""
    for s in (-1.0, 1.0):
        y = s * (hy + over)
        tube(mesh, mats["wood2"], [(-hx - over, y, z), (hx + over, y, z)],
             beam_r, beam_r * 0.94, sides=6)
    for s in (-1.0, 1.0):
        x = s * (hx + over * 0.6)
        tube(mesh, mats["wood2"], [(x, -hy - over, z + beam_r * 0.35),
                                   (x, hy + over, z + beam_r * 0.35)],
             beam_r * 0.86, beam_r * 0.86, sides=6)
    for i in range(n_cross):
        x = -hx + 2.0 * hx * (i + 0.5) / n_cross
        tube(mesh, mats["wood"], [(x, -hy - over * 0.4, z + beam_r * 0.9),
                                  (x, hy + over * 0.4, z + beam_r * 0.9)],
             beam_r * 0.6, beam_r * 0.6, sides=5)
    for sx in (-1.0, 1.0):
        for sy in (-1.0, 1.0):
            c = (sx * (hx + over), sy * (hy + over), z + beam_r * 0.2)
            cord_wrap(mesh, mats["bind"], c, (0, 0, 1), beam_r * 1.9,
                      turns=2.4, cord_r=0.012)
            # 梁头穿出
            tube(mesh, mats["wood2"],
                 [(sx * (hx + over), sy * (hy + over), z),
                  (sx * (hx + over + 0.18), sy * (hy + over + 0.18 * sy), z + 0.02)],
                 beam_r * 0.55, beam_r * 0.4, sides=4)


def pleated_hide(mesh, mats, rng, cx, y, z_top, width, height, pleats=7,
                 mat="hide_patch", thick=0.013, amp=0.052):
    """门廊下的带褶兽皮：垂直三角波折痕，下摆褶更深。"""
    nu = max(10, pleats * 3)
    nv = 5
    grid, norms = [], []
    for iv in range(nv + 1):
        t = iv / float(nv)
        row, nrow = [], []
        for iu in range(nu + 1):
            u = iu / float(nu)
            tri = 2.0 * abs(((u * pleats) % 1.0) - 0.5) - 0.5
            yy = y + tri * amp * (0.35 + 0.85 * t)
            zz = z_top - height * t * (1.0 + 0.10 * tri)
            x = cx - width * 0.5 + width * u
            row.append(v3(x, yy, zz))
            nrow.append(v3(0.0, 1.0, 0.0))
        grid.append(row)
        norms.append(nrow)
    surface_plate(mesh, mats[mat], grid, norms, thick=thick, top_rim=True)
    # 上沿绑绳 + 下摆垂坠
    tube(mesh, mats["bind"], [(cx - width * 0.5, y, z_top + 0.012),
                              (cx + width * 0.5, y, z_top + 0.012)],
         0.012, 0.012, sides=4)
    bottom = grid[-1]
    nb = []
    for p in bottom:
        nb.append(v3(0.0, 1.0, 0.0))
    hem_fringe(mesh, mats, rng, bottom, nb, 5, drop=(0.05, 0.09),
               width=0.035, mat="hide_patch")
# ================================================================
# dome → 编壁棚屋：圆形水平编织墙 + 外挑檐 + 3 层低矮草帽
# ================================================================

def build_dome(mesh, mats, rng, p):
    wr = p["wall_r"]
    wh = p["wall_h"]
    dh = p["door_half"]
    seg = p["wall_seg"]
    a0 = DOOR + dh
    a1 = DOOR - dh + TAU
    # ---- 1) 圆形水平编织墙（门洞处断开）
    samples = []
    for i in range(seg + 1):
        a = a0 + (a1 - a0) * i / seg
        samples.append((v3(wr * math.cos(a), wr * math.sin(a), 0.0),
                        v3(math.cos(a), math.sin(a), 0.0)))
    woven_panel(mesh, mats, samples, lambda u: wh, p["weaver_z"], 0.0,
                stake_step=0.46, stake_r=0.033, weaver_r=0.019, amp=0.050,
                mat_stake="wood", mat_weave="bind", mat_back="thatch2",
                back_off=0.080, rng=rng, top_poke=0.06, lean=0.022,
                back_thick=0.022, weaver_sides=4, stake_sides=4)
    # 内衬（门缝看进去的暗）
    cyl_wall(mesh, mats["interior"], wr * 0.955, 0.0, wh, sides=seg,
             inward=True)
    disc(mesh, mats["interior"], wr * 0.955, 0.01, sides=seg, up=True)
    # 墙顶压圈 + 绑扎
    ring_tube(mesh, mats["wood2"], wr - 0.03, wh + 0.005, 0.030, n=seg)
    for k in range(7):
        a = a0 + (a1 - a0) * (k + 0.5) / 7.0
        cord_wrap(mesh, mats["bind"], (wr * math.cos(a), wr * math.sin(a), wh - 0.05),
                  (0, 0, 1), 0.075, turns=2.2, cord_r=0.011)
    # ---- 2) 外挑檐：14 根短椽 + 檐圈 + 草束下摆
    er = p["eave_r"]
    ez = p["eave_z"]
    en = p["eave_n"]
    for i in range(en):
        a = TAU * i / en + 0.08
        c, s = math.cos(a), math.sin(a)
        tube(mesh, mats["wood"],
             [(wr * 0.99 * c, wr * 0.99 * s, wh + 0.02),
              (er * c, er * s, ez)],
             0.034, 0.026, sides=4)
        tube(mesh, mats["wood2"],
             [(wr * 0.97 * c, wr * 0.97 * s, wh + 0.09),
              (er * 0.96 * c, er * 0.96 * s, ez + 0.055)],
             0.020, 0.016, sides=4)
        if i % 2 == 0:
            cord_wrap(mesh, mats["bind"], (er * 0.985 * c, er * 0.985 * s, ez + 0.01),
                      ((c, s, 0.0)), 0.048, turns=2.0, cord_r=0.010)
    ring_tube(mesh, mats["wood2"], er, ez - 0.025, 0.032, n=en * 2)
    eave_pts = []
    eave_nr = []
    for i in range(en * 2):
        a = TAU * i / (en * 2)
        eave_pts.append(v3(er * 1.035 * math.cos(a), er * 1.035 * math.sin(a),
                           ez - 0.05))
        eave_nr.append(v3(math.cos(a), math.sin(a), 0.0))
    hem_skirt(mesh, mats, rng, eave_pts, eave_nr, 72, drop=(0.105, 0.165),
              flare=0.055, mat="thatch2")
    # ---- 3) 低矮 3 层重叠草帽（坡度 24.7°，顶角 130.6°）
    hr = p["hat_r"]
    hz0 = p["hat_z0"]
    hh = p["hat_h"]
    htr = p["hat_top_r"]
    hn = p["hat_n"]

    def hp(a, t):
        r = hr + (htr - hr) * t
        z = hz0 + hh * (t ** 0.92)
        return v3(r * math.cos(a), r * math.sin(a), z)

    def hnr(a, t):
        dt = 1e-3
        p1 = hp(a, max(0.0, t - dt))
        p2 = hp(a, min(1.0, t + dt))
        tg = (p2 - p1).normalized()
        tt = v3(-math.sin(a), math.cos(a), 0.0)
        return tt.cross(tg).normalized()

    hat_mats = ("thatch2", "thatch", "thatch3")
    for k, (ta, tb) in enumerate(p["hat_courses"]):
        off = 0.020 + k * 0.030
        npl = hn
        span = TAU / npl
        for i in range(npl):
            ja = TAU * i / npl + k * 0.19 + rr(rng, -0.02, 0.02)
            jb = ja + span - (0.055 / max(0.4, hr * (1.0 - ta)))
            grid, norms = [], []
            for iv in range(4):
                tv = ta + (tb - ta) * (iv / 3.0)
                row, nrow = [], []
                for iu in range(6):
                    uu = iu / 5.0
                    a = ja + (jb - ja) * uu
                    pp = hp(a, tv)
                    nrm = hnr(a, tv)
                    droop = 0.0
                    if iv == 3:
                        droop = 0.022 * math.sin(math.pi * uu) + 0.008
                    row.append(pp + nrm * off + v3(0, 0, -droop))
                    nrow.append(nrm)
                grid.append(row)
                norms.append(nrow)
            surface_plate(mesh, mats[hat_mats[k]], grid, norms, thick=0.012,
                          side_rims=True)
    # 草帽层间压条（阶梯阴影线）
    for k, (ta, tb) in enumerate(p["hat_courses"]):
        if k == 0:
            continue
        t = ta
        r = hr + (htr - hr) * t
        z = hz0 + hh * (t ** 0.92) + 0.030
        ring_tube(mesh, mats["wood"], r, z, 0.015, n=hn * 2)
    # ---- 4) 6 根弯肋（外表面） + 杆头穿出 + 顶部烟孔环
    for i in range(6):
        a = DOOR + math.pi / 6.0 + TAU * i / 6.0
        c, s = math.cos(a), math.sin(a)
        p0 = (2.15 * c, 2.15 * s, 0.985)
        pc = (0.96 * c, 0.96 * s, 1.90)
        p1 = (0.10 * c, 0.10 * s, 2.28)
        pts = arc_points(p0, pc, p1, n=11)
        tube(mesh, mats["wood2"], pts, 0.044, 0.024, sides=5)
        cord_wrap(mesh, mats["bind"], (2.02 * c, 2.02 * s, 1.108), (c, s, 0.0),
                  0.062, turns=2.2, cord_r=0.010)
        cord_wrap(mesh, mats["bind"], (0.19 * c, 0.19 * s, 2.040), ((c, s, 0.0)),
                  0.030, turns=2.0, cord_r=0.008)
    smoke_ring(mesh, mats, p["hat_top_r"], hz0 + hh * 0.995, 0.030, 0.24,
               mat_ring="wood2", mat_in="interior", n=12)
    # 杆头骨饰
    for i in range(6):
        a = DOOR + math.pi / 6.0 + TAU * i / 6.0
        vs, fs = xform_geo(sphere_geo(3, 5),
                           (0.10 * math.cos(a), 0.10 * math.sin(a), 2.315),
                           (0.035, 0.035, 0.045), a, 0.0, 'X')
        mesh.add(mats["bone"], vs, fs)
    # ---- 5) 6 根立腿（撑檐圈）+ 落地压圈
    for i in range(6):
        a = DOOR + math.pi / 6.0 + TAU * i / 6.0
        c, s = math.cos(a), math.sin(a)
        tube(mesh, mats["wood"],
             [(2.16 * c, 2.16 * s, 0.0), (2.16 * c, 2.16 * s, 1.145)],
             0.050, 0.040, sides=5)
        cord_wrap(mesh, mats["bind"], (2.16 * c, 2.16 * s, 0.985), (0, 0, 1),
                  0.062, turns=2.2, cord_r=0.011)
        cord_wrap(mesh, mats["bind"], (2.16 * c, 2.16 * s, 0.10), (0, 0, 1),
                  0.060, turns=2.0, cord_r=0.010)
    # ---- 6) 编织下摆（垂坠 8-12 cm） + 压石
    bp, bn = [], []
    for i in range(30):
        a = a0 + (a1 - a0) * i / 29.0
        bp.append(v3(wr * 1.008 * math.cos(a), wr * 1.008 * math.sin(a), 0.115))
        bn.append(v3(math.cos(a), math.sin(a), 0.0))
    hem_skirt(mesh, mats, rng, bp, bn, 46, drop=(0.085, 0.115), flare=0.022,
              mat="thatch")
    sp, sn = [], []
    for i in range(12):
        a = a0 + (a1 - a0) * (i + 0.5) / 12.0
        sp.append(v3(wr * 1.03 * math.cos(a), wr * 1.03 * math.sin(a), 0.0))
        sn.append(v3(math.cos(a), math.sin(a), 0.0))
    press_stones(mesh, mats, rng, sp, sn, 9, sx=0.13, sy=0.105, sz=0.062)
    # ---- 7) 门：缺口 + 门框 + 兽皮帘
    c, s = math.cos(DOOR), math.sin(DOOR)
    lw = wr * math.sin(dh)
    for sg in (-1.0, 1.0):
        a = DOOR + sg * dh
        cx, sy_ = math.cos(a) * wr, math.sin(a) * wr
        tube(mesh, mats["wood"], [(cx, sy_, -0.02), (cx, sy_, wh + 0.12)],
             0.045, 0.038, sides=5)
        cord_wrap(mesh, mats["bind"], (cx, sy_, wh - 0.10), (0, 0, 1), 0.055,
                  turns=2.0, cord_r=0.010)
    # 门楣：沿弦搭在两根门柱上
    ax, ay = math.cos(DOOR + dh) * wr, math.sin(DOOR + dh) * wr
    bx, by = math.cos(DOOR - dh) * wr, math.sin(DOOR - dh) * wr
    tube(mesh, mats["wood"],
         [(ax, ay, wh + 0.05), (bx, by, wh + 0.05)], 0.042, 0.042, sides=5)
    for f in (0.15, 0.5, 0.85):
        xx = ax + (bx - ax) * f
        yy = ay + (by - ay) * f
        cord_wrap(mesh, mats["bind"], (xx, yy, wh + 0.05), (1, 0, 0), 0.055,
                  turns=2.0, cord_r=0.009)
    # 兽皮帘：左片垂到地，右片只垂到 0.62 并卷起，露出门洞暗缝
    cy0 = (ay + by) * 0.5 - 0.05
    panels = ((-lw - 0.02, 0.02, 0.02, "hide"),
              (0.04, lw + 0.02, 0.98, "hide_patch"))
    for x0, x1, zb, mm in panels:
        fw = x1 - x0
        grid, norms = [], []
        for iv in range(5):
            t = iv / 4.0
            row, nrow = [], []
            for iu in range(5):
                u = iu / 4.0
                x = x0 + fw * u
                bulge = 0.030 * math.sin(math.pi * u) * (0.35 + 0.65 * t)
                yy = (cy0 - bulge + 0.014 * math.cos(math.pi * 3.0 * u)
                      * (0.3 + 0.7 * t))
                zz = wh + 0.03 - (wh + 0.01 - zb) * t
                row.append(v3(x, yy, zz))
                nrow.append(v3(0.15 * math.sin(math.pi * u), -1.0, 0.0))
            grid.append(row)
            norms.append(nrow)
        surface_plate(mesh, mats[mm], grid, norms, thick=0.012, top_rim=True)
        tube(mesh, mats["bind"], [(x0, cy0, wh + 0.035), (x1, cy0, wh + 0.035)],
             0.011, 0.011, sides=4)
        if zb > 0.2:
            tube(mesh, mats[mm], [(x0, cy0 - 0.02, zb), (x1, cy0 - 0.02, zb)],
                 0.045, 0.045, sides=6)
            for f in (0.2, 0.8):
                cord_wrap(mesh, mats["bind"], (x0 + fw * f, cy0 - 0.02, zb),
                          (0, 1, 0), 0.052, turns=1.6, cord_r=0.008)
    # 门槛
    vv = [(-lw - 0.05, (ay + by) * 0.5 - 0.06, -0.01),
          (-lw - 0.05, (ay + by) * 0.5 + 0.06, -0.01),
          (lw + 0.05, (ay + by) * 0.5 + 0.06, -0.01),
          (lw + 0.05, (ay + by) * 0.5 - 0.06, -0.01)]
    mesh.add(mats["wood2"], vv, [(0, 1, 2, 3)])
    print("[dome] wall_r=%.2f h=%.2f door=%.2fm" % (wr, hz0 + hh, lw * 2.0))
# ================================================================
# tipi/chief → 拱杆长屋：抛物线拱屋面 + 6 根弯杆过脊 + 4 层板 + 内凹门斗
# ================================================================

def build_longhouse(mesh, mats, rng, p):
    hx = p["hx"]
    hyo = p["hy_out"]
    rz = p["ridge_z"]
    rx = hx + p["roof_over"]
    dx = p["door_x"]
    dy = p["door_y"]
    dcz = p["door_ceil"]
    dn = p["door_open_y"]
    clip = (-dx - 0.02, dx + 0.02, -3.2, dn, -0.40, dcz + 0.30)

    # ---- 1) 4 层蒙皮板（每层 4 块板沿 x 拼，层间外移 + 阶梯错缝）
    for k, (sa, sb, mm) in enumerate(p["courses"]):
        off = p["plate_off0"] + k * p["plate_off_step"]
        thick = 0.009 + 0.0010 * k
        for (x0, x1) in _boards(-rx, rx, 1.34):
            for side in (-1.0, 1.0):
                grid, norms = [], []
                for iv in range(5):
                    t = sa + (sb - sa) * iv / 4.0
                    row, nrow = [], []
                    for iu in range(5):
                        u = iu / 4.0
                        x = x0 + (x1 - x0) * u
                        pt, nr = roof_pt(x, side, t, rz, hyo)
                        droop = 0.0
                        if iv == 4:
                            droop = 0.022 * math.sin(math.pi * u) + 0.006
                        row.append(pt + nr * off + v3(0.0, 0.0, -droop))
                        nrow.append(nr)
                    grid.append(row)
                    norms.append(nrow)
                surface_plate(mesh, mats[mm], grid, norms, thick=thick,
                              clip=clip)
    # ---- 2) 6 根弯杆：脚部起弯 → 屋脊汇合 → 杆头交叉穿出
    for x in p["rib_x"]:
        for side in (-1.0, 1.0):
            pts = roof_rib_pts(p, x, side, n=15)
            tube(mesh, mats["wood"], pts, p["rib_r0"], p["rib_r1"], sides=5)
            foot = Vector(pts[0])
            cord_wrap(mesh, mats["bind"],
                      (foot.x, foot.y, max(0.10, foot.z)), (0, 0, 1),
                      p["rib_r0"] * 1.15, turns=2.2, cord_r=0.011)
    # 脊杆
    tube(mesh, mats["wood2"],
         [(-rx - 0.10, 0.0, rz + 0.012), (rx + 0.10, 0.0, rz + 0.012)],
         p["ridge_r"], p["ridge_r"], sides=6)
    # 脊上绑扎（每个杆位）
    for x in p["rib_x"]:
        cord_wrap(mesh, mats["bind"], (x, 0.0, rz + 0.052), (0, 1, 0),
                  0.082, turns=2.6, cord_r=0.012)
    # ---- 3) 两道纵向檩（压在板上、弯杆之下）
    for s in p["purlin_s"]:
        for side in (-1.0, 1.0):
            pt, nr = roof_pt(0.0, side, s, rz, hyo)
            y = pt.y + nr.y * 0.098
            z = pt.z + nr.z * 0.098
            tube(mesh, mats["wood2"], [(-rx - 0.04, y, z), (rx + 0.04, y, z)],
                 0.030, 0.030, sides=5)
            for x in p["rib_x"][1::2]:
                cord_wrap(mesh, mats["bind"], (x, y, z + 0.02), (1, 0, 0),
                          0.058, turns=2.0, cord_r=0.0095)
    # ---- 4) 两端山墙编织片
    for sx in (-1.0, 1.0):
        gable_wall(mesh, mats, rng, sx * hx, sx, hyo, rz,
                   mat_plate="hide", sample_n=12, stake_step=0.45)
    # ---- 5) 内凹门斗
    # 屋面在 y=±hy_out 处落到地面，挖缺后上缘自然是屋面自身的翻边（门楣挑檐），
    # 所以门斗 = 两侧竖板 + 深处暗背板 + 双柱门框 + 卷起的门帘。
    for sx in (-1.0, 1.0):
        # 侧板拆成 3 片错位的皮板：整片大平板在 3/4 视角会吃出一道像玻璃的高光
        y0 = -hyo - 0.02
        y1 = dn + 0.02
        for k in range(3):
            ya = y0 + (y1 - y0) * (k / 3.0)
            yb = y0 + (y1 - y0) * ((k + 1) / 3.0)
            xo = sx * (dx + 0.010 + 0.009 * (k % 2))
            zt = dcz - 0.012 * (k % 2)
            vv = [(xo, ya, 0.0), (xo, yb, 0.0), (xo, yb, zt), (xo, ya, zt)]
            two_sided(mesh, mats["hide_patch" if k % 2 else "hide"], vv,
                      [(0, 1, 2, 3)], back=0.014)
        x = sx * (dx + 0.012)
        tube(mesh, mats["wood2"],
             [(x, -hyo - 0.02, 0.03), (x, dn + 0.02, dcz - 0.06)],
             0.030, 0.024, sides=4)
        cord_wrap(mesh, mats["bind"], (x, dn + 0.02, 0.30), (1, 0, 0), 0.048,
                  turns=2.0, cord_r=0.0095)
    # 门斗深处的暗背板（帐篷内部）
    bx = dx + 0.075
    vv = [(-bx, dn - 0.006, 0.0), (bx, dn - 0.006, 0.0),
          (bx, dn - 0.006, dcz + 0.02), (-bx, dn - 0.006, dcz + 0.02)]
    mesh.add(mats["interior"], vv, [(0, 1, 2, 3)])
    # 门楣横木（贴着翻边下沿）
    tube(mesh, mats["wood2"], [(-dx - 0.10, dn - 0.05, dcz),
                               (dx + 0.10, dn - 0.05, dcz)],
         0.040, 0.040, sides=5)
    # 双柱门框 + 卷起的门帘
    for sx in (-1.0, 1.0):
        x = sx * (dx - 0.075)
        tube(mesh, mats["wood"], [(x, dy, 0.0), (x, dy, dcz - 0.03)],
             0.048, 0.042, sides=5)
        cord_wrap(mesh, mats["bind"], (x, dy, dcz - 0.20), (1, 0, 0), 0.056,
                  turns=2.0, cord_r=0.010)
        cord_wrap(mesh, mats["bind"], (x, dy, 0.14), (1, 0, 0), 0.056,
                  turns=2.0, cord_r=0.010)
    tube(mesh, mats["wood"],
         [(-dx + 0.02, dy, dcz - 0.06), (dx - 0.02, dy, dcz - 0.06)],
         0.038, 0.038, sides=5)
    curtain_roll(mesh, mats, rng, -dx + 0.10, dx - 0.10, dy,
                 dcz - 0.115, r=0.072, mat="hide_patch")
    # 门槛 + 门外土台
    vv = [(-dx - 0.04, dy - 0.06, 0.0), (dx + 0.04, dy - 0.06, 0.0),
          (dx + 0.04, dy + 0.10, 0.0), (-dx - 0.04, dy + 0.10, 0.0)]
    mesh.add(mats["wood2"], vv, [(0, 1, 2, 3)])
    vv = [(-dx - 0.16, -hyo - 0.30, 0.005), (dx + 0.16, -hyo - 0.30, 0.005),
          (dx + 0.16, dy - 0.10, 0.005), (-dx - 0.16, dy - 0.10, 0.005)]
    mesh.add(mats["mud"], vv, [(0, 1, 2, 3)])
    # ---- 6) 下摆编织垂坠 + 压石
    for side in (-1.0, 1.0):
        hp, hn = [], []
        for i in range(13):
            x = -rx + 2.0 * rx * i / 12.0
            hp.append(v3(x, side * (hyo + 0.045), 0.155))
            hn.append(v3(0.0, side, 0.0))
        hem_skirt(mesh, mats, rng, hp, hn, 30, drop=(0.11, 0.155),
                  flare=0.045, mat="thatch")
        sp, sn = [], []
        for i in range(9):
            x = -rx + 1.1 + 2.0 * (rx - 1.1) * i / 8.0
            sp.append(v3(x, side * (hyo + 0.115), 0.0))
            sn.append(v3(0.0, side, 0.0))
        press_stones(mesh, mats, rng, sp, sn, p["n_stones"] // 2 + 1,
                     sx=0.150, sy=0.125, sz=0.072)
    # 山墙脚压石
    for sx in (-1.0, 1.0):
        sp, sn = [], []
        for i in range(5):
            y = -hyo + 2.0 * hyo * i / 4.0
            sp.append(v3(sx * (hx + 0.10), y, 0.0))
            sn.append(v3(sx, 0.0, 0.0))
        press_stones(mesh, mats, rng, sp, sn, 3, sx=0.14, sy=0.12, sz=0.066)


def build_tipi(mesh, mats, rng, p):
    build_longhouse(mesh, mats, rng, p)
    print("[tipi] ridge=%.2f span=%.2f door=%.2fx%.2f"
          % (p["ridge_z"], 2 * (p["hx"] + p["roof_over"]), 2 * p["door_x"],
             p["door_ceil"]))


def build_chief(mesh, mats, rng, p):
    build_longhouse(mesh, mats, rng, p)
    hx = p["hx"]
    hyo = p["hy_out"]
    rz = p["ridge_z"]
    # ---- 基座原木地梁
    deck_beams(mesh, mats, rng, hx, hyo + 0.07, 0.060, beam_r=0.078,
               over=0.18, n_cross=5)
    # ---- 门廊：4 柱 + 前伸 1.1m 的坡顶编织顶棚
    py = p["porch_y"]
    pz = p["porch_z"]
    cy0 = p["canopy_y0"]
    czf = p["canopy_z0"]
    czb = rz * (1.0 - (abs(cy0) / hyo) ** 2) + 0.035
    for x in p["porch_posts"]:
        tube(mesh, mats["wood"], [(x, py, 0.0), (x, py, pz)], 0.058, 0.050,
             sides=6)
        tube(mesh, mats["wood2"], [(x, py, pz), (x, py, pz + 0.22)], 0.040,
             0.028, sides=5)
        for zz in (0.42, pz - 0.20):
            cord_wrap(mesh, mats["bind"], (x, py, zz), (0, 0, 1), 0.068,
                      turns=2.2, cord_r=0.011)
        cord_wrap(mesh, mats["bind"], (x, py, pz - 0.03), (1, 0, 0), 0.066,
                  turns=2.0, cord_r=0.010)
        # 柱脚压石
        vs, fs = xform_geo(sphere_geo(3, 5), (x, py, 0.02),
                           (0.155, 0.135, 0.070), 0.7 + x, 0.0, 'X')
        mesh.add(mats["mud"], vs, fs)
    # 门廊横梁（前梁 + 贴墙梁）
    tube(mesh, mats["wood2"], [(-p["porch_w"] - 0.10, py, pz + 0.03),
                               (p["porch_w"] + 0.10, py, pz + 0.03)],
         0.048, 0.048, sides=5)
    tube(mesh, mats["wood2"], [(-p["porch_w"] - 0.10, cy0, czb - 0.05),
                               (p["porch_w"] + 0.10, cy0, czb - 0.05)],
         0.046, 0.046, sides=5)
    # 椽 5 根 + 横向柔条 4 道
    for i in range(5):
        x = -p["porch_w"] + 2.0 * p["porch_w"] * i / 4.0
        tube(mesh, mats["wood"],
             [(x, py - 0.02, pz + 0.05), (x, cy0, czb - 0.02)], 0.030, 0.024,
             sides=4)
        for yy, zz in ((cy0 + (py - cy0) * 0.34, czb + (czf - czb) * 0.34),
                       (cy0 + (py - cy0) * 0.70, czb + (czf - czb) * 0.70)):
            cord_wrap(mesh, mats["bind"], (x, yy, zz + 0.03), (1, 0, 0), 0.036,
                      turns=1.8, cord_r=0.008)
    for i in range(4):
        t = i / 3.0
        y = cy0 + (py - cy0) * t
        zz = czb + (czf - czb) * t
        tube(mesh, mats["bind"], [(-p["porch_w"] - 0.07, y, zz + 0.035),
                                  (p["porch_w"] + 0.07, y, zz + 0.035)],
             0.016, 0.016, sides=4)
    grid, norms = [], []
    for iv in range(4):
        t = iv / 3.0
        row, nrow = [], []
        for iu in range(9):
            u = iu / 8.0
            sag = 0.014 * math.sin(math.pi * u)
            row.append(v3(-p["porch_w"] - 0.12 + (2 * p["porch_w"] + 0.24) * u,
                          cy0 - 0.14 + (py - cy0 + 0.20) * t,
                          czb + (czf - czb) * t + 0.055 - sag))
            nrow.append(v3(0.0, 0.0, 1.0))
        grid.append(row)
        norms.append(nrow)
    surface_plate(mesh, mats["thatch2"], grid, norms, thick=0.014,
                  top_rim=True)
    for iu_e in (0, 8):
        for iv in range(3):
            cord_wrap(mesh, mats["bind"],
                      (grid[iv][iu_e][0], grid[iv][iu_e][1],
                       grid[iv][iu_e][2] + 0.02), (0, 1, 0), 0.030, turns=1.6,
                      cord_r=0.008)
    hem_skirt(mesh, mats, rng,
              [(grid[-1][i][0], grid[-1][i][1], czf + 0.045) for i in range(9)],
              [v3(0.0, 0.0, 1.0)] * 9, 18, drop=(0.10, 0.15), flare=0.022,
              mat="thatch")
    # 棚下 3 片带褶兽皮（挂在门廊前沿，遮住门斗上方）
    for i, cx in enumerate((-1.24, 0.0, 1.24)):
        pleated_hide(mesh, mats, rng, cx, py + 0.075, pz - 0.03, 1.30, 0.90,
                     pleats=7, mat="hide" if i % 2 else "hide_patch")
    # ---- 屋脊两端挑高雕纹柱（从地面竖起到 3.95）
    for sx in (-1.0, 1.0):
        totem(mesh, mats, rng, sx * p["totem_x"], 0.0, 0.0, p["totem_top"])
        tube(mesh, mats["wood2"],
             [(sx * p["totem_x"], 0.0, 2.28), (sx * (p["totem_x"] - 0.46), 0.0,
                                               rz + 0.08)],
             0.032, 0.024, sides=4)
        cord_wrap(mesh, mats["bind"], (sx * p["totem_x"], 0.0, 2.28), (1, 0, 0),
                  0.070, turns=2.2, cord_r=0.011)
    print("[chief] ridge=%.2f canopy=%.2f..%.2f totem=%.2f"
          % (rz, czf, czb, p["totem_top"]))
# ================================================================
# oval → 半地下土屋：阶梯式草皮/泥块层 + 下沉门斗 + 烟孔 + 穿出杆头
# ================================================================

CAP_PROFILE = ((1.52, 0.755), (1.62, 0.620), (1.70, 0.462), (1.76, 0.305),
               (1.80, 0.215))


def _ell_ring(rx, ry, f, z, na, phase=0.0):
    return [(rx * f * math.cos(TAU * i / na + phase),
             ry * f * math.sin(TAU * i / na + phase), z) for i in range(na)]


def mound_band(mesh, mat, rx, ry, rings, na=44, clip=None):
    """rings=[(z, f), ...] 由下到上的椭圆环，连成侧壁。"""
    verts = []
    for (z, f) in rings:
        verts.extend(_ell_ring(rx, ry, f, z, na))
    faces = []
    for k in range(len(rings) - 1):
        b0, b1 = k * na, (k + 1) * na
        for i in range(na):
            j = (i + 1) % na
            faces.append((b0 + i, b0 + j, b1 + j, b1 + i))
    if clip:
        faces = clip_faces(verts, faces, clip)
    mesh.add(mat, verts, faces)


def mound_ring(mesh, mat, rx, ry, z, f_in, f_out, na=44, up=True, clip=None):
    """水平环带（退台踏面 / 外挑下阴影面）。"""
    verts = []
    verts.extend(_ell_ring(rx, ry, f_in, z, na))
    verts.extend(_ell_ring(rx, ry, f_out, z, na))
    faces = []
    for i in range(na):
        j = (i + 1) % na
        if up:
            faces.append((i, j, na + j, na + i))
        else:
            faces.append((i, na + i, na + j, j))
    if clip:
        faces = clip_faces(verts, faces, clip)
    mesh.add(mat, verts, faces)


def _plate(mesh, mat, pts, two=False, back=0.008):
    if two:
        two_sided(mesh, mat, pts, [(0, 1, 2, 3)], back=back)
    else:
        mesh.add(mat, pts, [(0, 1, 2, 3)])


def _lip(mesh, mats, rng, rx, ry, f, z, teeth, drop, flare, mat):
    pts, nrm = [], []
    for i in range(teeth + 1):
        a = TAU * (i % teeth) / teeth
        pts.append(v3(rx * f * math.cos(a), ry * f * math.sin(a), z))
        nrm.append(v3(math.cos(a), math.sin(a), 0.18))
    hem_skirt(mesh, mats, rng, pts, nrm, teeth, drop=drop, flare=flare,
              mat=mat)


def build_oval(mesh, mats, rng, p):
    rx = p["rx"]
    ry = p["ry"]
    na = p["tier_na"]
    dw = p["door_w"]
    dh = p["door_h"]
    pz = p["pit"][4]
    tiers = p["tiers"]
    hz = pz + dh
    tier_mat = ("mud", "thatch2", "mud", "thatch", "thatch2")
    # 门斗（vestibule）：贴土丘脚下的矮屋，内部是下沉 0.10 的暗通道
    vx = 0.70
    vy0 = -2.28
    vy1 = -1.28
    vback = vy1 - 0.06
    v_h0 = 1.02
    v_h1 = 1.16

    # ---- 1) 阶梯式草皮/泥块层：外挑 1.5% + 退台阴影 + 草皮垂唇
    f_prev = 1.0
    for k, (z0, z1, f) in enumerate(tiers):
        mat = mats[tier_mat[k % len(tier_mat)]]
        base_f = f_prev if k == 0 else f_prev * 1.015
        if k:
            mound_ring(mesh, mats["hide_patch"], rx, ry, z0, f_prev, base_f,
                       na=na, up=False)
            _lip(mesh, mats, rng, rx, ry, base_f, z0 + 0.004, na,
                 (0.045, 0.068), 0.024,
                 "thatch3" if k % 2 else "thatch2")
        zz = z0 + (0.0 if k == 0 else 0.012)
        mound_band(mesh, mat, rx, ry, [(zz, base_f * 0.999), (z1, f)], na=na)
        mound_ring(mesh, mat, rx, ry, z1, f, f * 1.004, na=na, up=True)
        f_prev = f
    # ---- 2) 顶部低穹 + 烟孔
    cap = list(CAP_PROFILE)
    mound_band(mesh, mats["thatch2"], rx, ry, cap, na=na)
    for k in range(len(cap) - 1):
        z0, f0 = cap[k]
        z1, f1 = cap[k + 1]
        mound_ring(mesh, mats["hide_patch"], rx, ry, z1, f1 * 0.99,
                   f0 * 1.004, na=na, up=False)
        if k < 2:
            _lip(mesh, mats, rng, rx, ry, f0 * 1.008, z1 + 0.003, na,
                 (0.040, 0.058), 0.018, "thatch3")
    sr = p["smoke_r"]
    zt = cap[-1][0]
    ft = cap[-1][1]
    verts = list(_ell_ring(rx, ry, ft, zt, na))
    for i in range(na):
        a = TAU * i / na
        verts.append((sr * math.cos(a), sr * math.sin(a), zt))
    faces = []
    for i in range(na):
        j = (i + 1) % na
        faces.append((i, j, na + j, na + i))
    mesh.add(mats["thatch2"], verts, faces)
    smoke_ring(mesh, mats, sr, zt, 0.026, 0.52, mat_ring="wood2", n=16)
    # ---- 3) 屋脊一圈横向穿出的杆头
    npole = 10
    for i in range(npole):
        a = TAU * i / npole + 0.11
        ca, sa = math.cos(a), math.sin(a)
        pa = v3(rx * 0.45 * ca, ry * 0.45 * sa, 1.665)
        pb = v3(rx * 0.92 * ca, ry * 0.92 * sa, 1.628)
        tube(mesh, mats["wood"], [pa, pb], 0.034, 0.023, sides=5)
        cord_wrap(mesh, mats["bind"], pa.lerp(pb, 0.30),
                  (ca, sa, 0.9), 0.042, turns=2.0, cord_r=0.009)
    # ---- 4) 门斗：两片侧墙（顶边随坡）+ 前墙（带门洞）+ 坡顶
    for s in (-1.0, 1.0):
        x = s * vx
        verts = [(x, vy0, pz), (x, vy1, pz), (x, vy1, v_h1), (x, vy0, v_h0)]
        two_sided(mesh, mats["mud"], verts, [(0, 1, 2, 3)], back=0.016)
        tube(mesh, mats["wood"], [(s * (vx + 0.02), vy0 + 0.03, pz + 0.06),
                                  (s * (vx + 0.02), vy1 - 0.04, v_h1 - 0.12)],
             0.040, 0.030, sides=4)
        cord_wrap(mesh, mats["bind"], (s * (vx + 0.02), vy0 + 0.26, pz + 0.26),
                  (0, 1, 0), 0.048, turns=2.0, cord_r=0.0095)
    # 前墙：左条 / 右条 / 门楣
    for s in (-1.0, 1.0):
        xa = s * vx
        xb = s * dw
        _plate(mesh, mats["mud"], [(xa, vy0, pz), (xb, vy0, pz),
                                   (xb, vy0, v_h0), (xa, vy0, v_h0)], two=True)
    _plate(mesh, mats["mud"], [(-dw, vy0, hz + 0.02), (dw, vy0, hz + 0.02),
                               (dw, vy0, v_h0), (-dw, vy0, v_h0)], two=True)
    # 前墙两道横绑 + 底部草皮带（打破一整片平面的"盒子感"）
    for zz in (pz + 0.30, pz + 0.62):
        for s in (-1.0, 1.0):
            tube(mesh, mats["bind"], [(s * vx, vy0 - 0.035, zz),
                                      (s * dw, vy0 - 0.035, zz)],
                 0.018, 0.018, sides=4)
    pts = [v3(-vx, vy0 - 0.03, pz + 0.05), v3(-dw, vy0 - 0.03, pz + 0.05)]
    hem_skirt(mesh, mats, rng, pts, [v3(0, -1, 0.2)] * 2, 6,
              drop=(0.055, 0.075), flare=0.014, mat="thatch2")
    pts = [v3(dw, vy0 - 0.03, pz + 0.05), v3(vx, vy0 - 0.03, pz + 0.05)]
    hem_skirt(mesh, mats, rng, pts, [v3(0, -1, 0.2)] * 2, 6,
              drop=(0.055, 0.075), flare=0.014, mat="thatch2")
    # 前墙上补两块兽皮补丁（打破整片素土面）
    for s in (-1.0, 1.0):
        x0 = s * (dw + 0.09)
        x1 = s * (vx - 0.06)
        xa, xb = min(x0, x1), max(x0, x1)
        _plate(mesh, mats["hide_patch"], [(xa, vy0 - 0.045, pz + 0.16),
                                          (xb, vy0 - 0.045, pz + 0.20),
                                          (xb, vy0 - 0.045, pz + 0.52),
                                          (xa, vy0 - 0.045, pz + 0.48)],
               two=True, back=0.006)
        for f in (0.18, 0.82):
            xx = xa + (xb - xa) * f
            tube(mesh, mats["bind"], [(xx, vy0 - 0.062, pz + 0.15),
                                      (xx, vy0 - 0.062, pz + 0.53)],
                 0.009, 0.009, sides=3)
    # 前檐草皮垂唇（挂到坡顶前缘外侧，否则被顶板挡住看不见）
    pts = [v3(-vx - 0.06, vy0 - 0.075, v_h0 + 0.012),
           v3(vx + 0.06, vy0 - 0.075, v_h0 + 0.012)]
    nrm = [v3(0.0, -1.0, 0.35), v3(0.0, -1.0, 0.35)]
    hem_skirt(mesh, mats, rng, pts, nrm, 12, drop=(0.080, 0.120),
              flare=0.030, mat="thatch3")
    # 坡顶（编草板）+ 边压杆 + 横绑
    _plate(mesh, mats["thatch3"], [(-vx - 0.05, vy0 - 0.07, v_h0 + 0.02),
                                  (vx + 0.05, vy0 - 0.07, v_h0 + 0.02),
                                  (vx + 0.05, vy1 + 0.04, v_h1 + 0.02),
                                  (-vx - 0.05, vy1 + 0.04, v_h1 + 0.02)])
    for s in (-1.0, 1.0):
        tube(mesh, mats["wood2"],
             [(s * (vx + 0.05), vy0 - 0.05, v_h0 + 0.05),
              (s * (vx + 0.05), vy1 + 0.03, v_h1 + 0.05)],
             0.034, 0.030, sides=4)
    for i in range(3):
        yy = vy0 + 0.12 + i * 0.32
        zz = v_h0 + (v_h1 - v_h0) * (yy - vy0) / (vy1 - vy0) + 0.045
        tube(mesh, mats["bind"], [(-vx - 0.04, yy, zz), (vx + 0.04, yy, zz)],
             0.017, 0.017, sides=4)
    # 顶上几卷草皮卷（压住编草板，打破平整的"桌面感"）
    for i in range(3):
        yy = vy0 + 0.16 + i * 0.30
        zz = v_h0 + (v_h1 - v_h0) * (yy - vy0) / (vy1 - vy0) + 0.030
        tube(mesh, mats["thatch"], [(-vx + 0.10, yy, zz),
                                    (vx - 0.10, yy, zz)],
             0.052, 0.046, sides=6)
    # ---- 5) 通道内部：地面 + 两壁 + 顶 + 尽端暗板
    _plate(mesh, mats["mud"], [(-vx + 0.02, vy0 + 0.01, pz - 0.02),
                               (vx - 0.02, vy0 + 0.01, pz - 0.02),
                               (vx - 0.02, vback, pz - 0.02),
                               (-vx + 0.02, vback, pz - 0.02)])
    _plate(mesh, mats["interior"],
           [(-vx, vback, pz - 0.03), (vx, vback, pz - 0.03),
            (vx, vback, v_h1), (-vx, vback, v_h1)])
    for s in (-1.0, 1.0):
        x = s * (vx - 0.02)
        _plate(mesh, mats["hide_patch"], [(x, vy0 + 0.01, pz), (x, vback, pz),
                                          (x, vback, v_h1 - 0.02),
                                          (x, vy0 + 0.01, v_h0 - 0.02)],
               two=True)
    _plate(mesh, mats["hide_patch"],
           [(-vx, vy0 + 0.01, v_h0 - 0.03), (vx, vy0 + 0.01, v_h0 - 0.03),
            (vx, vback, v_h1 - 0.03), (-vx, vback, v_h1 - 0.03)])
    # 门框双柱 + 门楣 + 卷起门帘
    for s in (-1.0, 1.0):
        x = s * (dw + 0.05)
        tube(mesh, mats["wood"], [(x, vy0 - 0.05, pz - 0.02),
                                  (x, vy0 - 0.05, hz - 0.04)],
             0.046, 0.038, sides=5)
        cord_wrap(mesh, mats["bind"], (x, vy0 - 0.05, pz + 0.26),
                  (1, 0, 0), 0.052, turns=2.0, cord_r=0.010)
    tube(mesh, mats["wood2"], [(-dw - 0.14, vy0 - 0.05, hz + 0.03),
                               (dw + 0.14, vy0 - 0.05, hz + 0.03)],
         0.042, 0.042, sides=5)
    curtain_roll(mesh, mats, rng, -dw + 0.03, dw - 0.03, vy0 - 0.11,
                 hz - 0.10, r=0.055, mat="hide_patch")
    # 门槛石 + 门前踏石
    _plate(mesh, mats["hide_patch"], [(-dw - 0.10, vy0 - 0.19, 0.015),
                                      (dw + 0.10, vy0 - 0.19, 0.015),
                                      (dw + 0.10, vy0 + 0.01, 0.015),
                                      (-dw - 0.10, vy0 + 0.01, 0.015)])
    for i in range(2):
        yy = vy0 - 0.30 - i * 0.30
        _plate(mesh, mats["hide_patch"],
               [(-0.34, yy - 0.13, 0.018 - i * 0.009),
                (0.34, yy - 0.13, 0.018 - i * 0.009),
                (0.34, yy + 0.13, 0.018 - i * 0.009),
                (-0.34, yy + 0.13, 0.018 - i * 0.009)])
    # ---- 6) 压石：门斗角部 + 前墙脚 + 土丘下摆
    pts, nrm = [], []
    for s in (-1.0, 1.0):
        for i in range(2):
            pts.append(v3(s * (vx + 0.075), vy0 + 0.10 + i * 0.42, 0.052))
            nrm.append(v3(s, 0.0, 0.55))
    for s in (-1.0, 0.0, 1.0):
        pts.append(v3(s * (vx - 0.10), vy0 - 0.10, 0.042))
        nrm.append(v3(s * 0.4, -1.0, 0.5))
    press_stones(mesh, mats, rng, pts, nrm, len(pts), sx=0.125, sy=0.105,
                 sz=0.058)
    pts, nrm = [], []
    for i in range(6):
        a = math.pi * (0.06 + 0.88 * i / 5.0)
        pts.append(v3(rx * 1.03 * math.cos(a), ry * 1.03 * math.sin(a), 0.0))
        nrm.append(v3(math.cos(a), math.sin(a), 0.0))
    press_stones(mesh, mats, rng, pts, nrm, 6, sx=0.15, sy=0.13, sz=0.072)
    print("[oval] tiers=%d top=%.2f pit=%.2f door=%.2fx%.2f vest=%.2fx%.2f"
          % (len(tiers), cap[-1][0], pz, 2 * dw, dh, 2 * vx, vy1 - vy0))
def setup_camera_lights(bbox_z, span_xy, door_ang):
    cam_data = bpy.data.cameras.new("GH_Cam")
    cam_data.lens = 50.0
    cam_data.clip_start = 0.05
    cam_data.clip_end = 100.0
    cam = bpy.data.objects.new("GH_Cam", cam_data)
    bpy.context.scene.collection.objects.link(cam)
    target = Vector((0.0, 0.0, bbox_z * 0.42))
    dist = max(span_xy, bbox_z) * 1.35 + 0.8
    el = math.radians(16.0)
    az_off = float(os.environ.get("GH_CAM_DELTA", "32"))
    az = door_ang - math.radians(az_off)    # 0=正对门，32=3/4 视角
    cam.location = target + Vector((math.cos(el) * math.cos(az) * dist,
                                    math.cos(el) * math.sin(az) * dist,
                                    math.sin(el) * dist))
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.camera = cam

    sun_data = bpy.data.lights.new("GH_Sun", type="SUN")
    sun_data.energy = 4.8
    sun_data.color = (1.0, 0.90, 0.72)
    sun = bpy.data.objects.new("GH_Sun", sun_data)
    sun.rotation_euler = (math.radians(32), 0.0, math.radians(35))
    bpy.context.scene.collection.objects.link(sun)

    fill_data = bpy.data.lights.new("GH_Fill", type="SUN")
    fill_data.energy = 0.8
    fill_data.color = (0.72, 0.82, 1.0)
    fill = bpy.data.objects.new("GH_Fill", fill_data)
    fill.rotation_euler = (math.radians(50), 0.0, math.radians(-145))
    bpy.context.scene.collection.objects.link(fill)

    w = bpy.context.scene.world
    if w is None:
        w = bpy.data.worlds.new("GH_World")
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
        sc.eevee.gtao_distance = 1.0
    except Exception:
        pass
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
# ================================================================
# 地面 / 描边 / 总装 / 主流程
# ================================================================

HULL_MATS = {"GH_Wood", "GH_Wood2", "GH_ThatchBase", "GH_Thatch", "GH_Thatch2",
             "GH_Thatch3", "GH_Mud", "GH_Hide", "GH_HidePatch", "GH_Bind",
             "GH_Bone"}
FINE_HULL = {"GH_Thatch2", "GH_Thatch3", "GH_Bone", "GH_Thatch", "GH_Bind"}
FLAT_SHADE = {"GH_Thatch", "GH_Thatch2", "GH_HidePatch", "GH_Thatch3"}
HULL_W = {"GH_Thatch": 0.0022, "GH_Thatch2": 0.0022, "GH_Thatch3": 0.0022,
          "GH_Bind": 0.005, "GH_Bone": 0.005, "GH_HidePatch": 0.006}


def add_ground(mats, mesh, radius, hole=None):
    step = 0.45
    n = max(4, int(round(radius * 2.0 / step)))
    step = radius * 2.0 / n
    verts = []
    idx = {}

    def vid(x, y):
        k = (round(x, 4), round(y, 4))
        got = idx.get(k)
        if got is None:
            got = len(verts)
            idx[k] = got
            verts.append((k[0], k[1], 0.0))
        return got

    faces = []
    for i in range(n):
        for j in range(n):
            x0 = -radius + i * step
            y0 = -radius + j * step
            x1 = x0 + step
            y1 = y0 + step
            if hole:
                cx = (x0 + x1) * 0.5
                cy = (y0 + y1) * 0.5
                if hole[0] <= cx <= hole[1] and hole[2] <= cy <= hole[3]:
                    continue
            faces.append((vid(x0, y0), vid(x1, y0), vid(x1, y1), vid(x0, y1)))
    mesh.add(mats["ground"], verts, faces)


def build_house(seed, variant_key, render_path=None, export_path=None):
    if variant_key not in PARAMS:
        raise SystemExit("unknown variant %r (have %s)" % (variant_key, list(PARAMS)))
    v = VARIANTS[variant_key]
    p = PARAMS[variant_key]
    clear_scene()
    mats = build_materials(v)
    mesh = MeshBatch()
    rng = random.Random(seed)
    fn = globals().get("build_" + variant_key)
    if fn is None:
        raise SystemExit("builder missing: build_" + variant_key)
    fn(mesh, mats, rng, p)
    mesh.flush(smooth=True)
    objs = [o for o in bpy.data.objects if o.type == 'MESH']
    for ob in objs:
        mn = ob.data.materials[0].name if ob.data.materials else ""
        if mn in FLAT_SHADE:
            ob.data.polygons.foreach_set("use_smooth",
                                         [False] * len(ob.data.polygons))
            ob.data.update()
    for ob in list(objs):
        mn = ob.data.materials[0].name if ob.data.materials else ""
        if mn in HULL_MATS and mn != "GH_Outline":
            w = HULL_W.get(mn)
            if w is None:
                w = 0.010 if mn in FINE_HULL else 0.010
            add_inverted_hull(ob, mats["outline"], w)
    tris = 0
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    nv = 0
    for ob in bpy.data.objects:
        if ob.type != 'MESH' or (ob.data.materials and
                                 ob.data.materials[0].name == "GH_Outline"):
            continue
        nv += len(ob.data.vertices)
        for poly in ob.data.polygons:
            tris += max(1, len(poly.vertices) - 2)
        for c in ob.bound_box:
            wc = ob.matrix_world @ Vector(c)
            lo.x = min(lo.x, wc.x)
            lo.y = min(lo.y, wc.y)
            lo.z = min(lo.z, wc.z)
            hi.x = max(hi.x, wc.x)
            hi.y = max(hi.y, wc.y)
            hi.z = max(hi.z, wc.z)
    span = max(hi.x - lo.x, hi.y - lo.y)
    print("[house] %-5s verts=%d tris=%d  h=%.2f  span=%.2f  base_z=%.2f"
          % (variant_key, nv, tris, hi.z, span, lo.z))
    for ob in bpy.data.objects:
        if ob.type == 'MESH':
            nm = ob.data.materials[0].name if ob.data.materials else "?"
            print("[tri] %-14s %5d polys" % (nm, len(ob.data.polygons)))
    if render_path:
        gmesh = MeshBatch()
        hole = p["pit"][:4] if variant_key == "oval" else None
        add_ground(mats, gmesh, 4.4, hole=hole)
        gmesh.flush(smooth=False)
        zoom = float(os.environ.get("GH_ZOOM", "1.0"))
        span_hint = max(span * 1.24, hi.z * 1.05) * zoom
        setup_camera_lights(hi.z, span_hint, DOOR)
        fl = bpy.data.objects.get("GH_Fill")
        if fl is not None:
            # 补光降低并偏暖：否则背光的大块蒙皮板会被蓝白补光洗成"磨砂玻璃"
            fl.data.energy = float(os.environ.get("GH_FILL", "0.40"))
            fl.data.color = (0.86, 0.84, 0.80)
        sn = bpy.data.objects.get("GH_Sun")
        if sn is not None:
            sn.data.energy = float(os.environ.get("GH_SUN", "2.9"))
        vs = bpy.context.scene.view_settings
        vs.view_transform = os.environ.get("GH_VIEW", "Standard")
        vs.look = "None"
        render_preview(render_path, res=(900, 760) if os.environ.get("GH_WIDE") else (780, 900))
    if export_path:
        for ob in list(bpy.data.objects):
            if ob.type in {'CAMERA', 'LIGHT'} or (
                    ob.type == 'MESH' and ob.data.materials
                    and ob.data.materials[0].name == "GH_Ground"):
                bpy.data.objects.remove(ob, do_unlink=True)
        flatten_vcol_for_export()
        bpy.ops.export_scene.gltf(filepath=export_path, export_format="GLB",
                                  export_apply=True)
        sz = os.path.getsize(export_path)
        print("[export] %s  %.1f KB" % (export_path, sz / 1024.0))


ORDER = ["dome", "tipi", "oval", "chief"]


def main():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    variant = None
    seed = None
    render_path = None
    export_path = None
    outdir = None
    do_all = False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--all":
            do_all = True
        elif a == "--variant":
            variant = argv[i + 1]
            i += 1
        elif a == "--render":
            render_path = argv[i + 1]
            i += 1
        elif a == "--export":
            export_path = argv[i + 1]
            i += 1
        elif a == "--outdir":
            outdir = argv[i + 1]
            i += 1
        elif a.isdigit():
            seed = int(a)
        i += 1
    if do_all:
        base = seed or 0
        outdir = outdir or os.getcwd()
        pv = os.path.join(outdir, "previews")
        os.makedirs(pv, exist_ok=True)
        for k, key in enumerate(ORDER):
            build_house(base + k * 101, key,
                        render_path=os.path.join(pv, "hut_%s.png" % key))
        return
    if variant is None:
        variant = "dome"
    build_house(1 if seed is None else seed, variant, render_path, export_path)


if __name__ == "__main__":
    main()
