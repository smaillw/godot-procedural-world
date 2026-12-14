"""石材生成器 — 异世界风 · 饥荒描边风 · 纯 bpy 管线。

复用 game_tree.py 基础设施（MeshBatch / Inverted Hull / 相机灯光 / 渲染）。

变体
====
    boulder  巨石：圆润风化大石块，icosphere + fBm 噪声位移
    cobble   碎石：棱角分明小碎块，低模 + 大幅位移
    mossy    苔石：巨石 + 上半球苔藓斑块
    shale    板岩：片状分层堆叠，每层错位微旋转

运行
====
    blender --background --factory-startup --python rock.py -- --all [--seed 1]
    blender --background --factory-startup --python rock.py -- --variant boulder 7 --render out.png --export out.glb
"""

import copy
import math
import os
import random
import sys
import time

import bpy
import bmesh
from mathutils import Matrix, Quaternion, Vector, noise

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game_tree as gt

# ================================================================ 参数

BASE_PARAMS = dict(
    size=1.0,              # 基础尺寸（米）
    squish=0.72,           # 上下压扁系数（越小越扁）
    # fBm 噪声位移
    fbm_octaves=4,
    fbm_lacunarity=2.1,
    fbm_gain=0.5,
    fbm_amp=0.28,          # 位移振幅（相对 size）
    fbm_base_freq=1.4,     # 基础频率
    # 描边
    outline_rock=0.020,
    outline_moss=0.006,
)

VARIANTS = dict(
    boulder=dict(
        label="巨石",
        color=(0.34, 0.32, 0.30),
        moss=False,
        shape=dict(size=1.10, squish=0.70, fbm_amp=0.30, fbm_base_freq=1.2),
        subdiv=3,
    ),
    cobble=dict(
        label="碎石",
        color=(0.40, 0.38, 0.35),
        moss=False,
        shape=dict(size=0.42, squish=0.78, fbm_amp=0.58, fbm_base_freq=2.8),
        subdiv=1,
    ),
    mossy=dict(
        label="苔石",
        color=(0.33, 0.31, 0.28),
        moss=True,
        shape=dict(size=0.90, squish=0.72, fbm_amp=0.28, fbm_base_freq=1.3),
        subdiv=3,
    ),
    shale=dict(
        label="板岩",
        color=(0.30, 0.29, 0.32),
        moss=False,
        layers=True,
        shape=dict(size=1.00, squish=0.55),
        subdiv=2,
    ),
    crystal=dict(
        label="晶簇岩",
        color=(0.28, 0.27, 0.30),
        moss=False,
        crystals=dict(color=(0.45, 0.22, 0.85), n=14, glow=2.5),
        shape=dict(size=0.95, squish=0.70, fbm_amp=0.28, fbm_base_freq=1.3),
        subdiv=3,
    ),
    pebble=dict(
        label="卵石堆",
        color=(0.38, 0.36, 0.33),
        moss=False,
        cluster=True,
        shape=dict(size=0.55, squish=0.72, fbm_amp=0.32, fbm_base_freq=1.6),
        subdiv=2,
    ),
    pillar=dict(
        label="石柱群",
        color=(0.24, 0.23, 0.22),
        moss=False,
        pillar=True,
        rune=True,
        shape=dict(size=1.0),
        subdiv=2,
    ),
    arch=dict(
        label="拱门群",
        color=(0.25, 0.24, 0.22),
        moss=False,
        arch=True,
        rune=True,
        shape=dict(size=1.0),
        subdiv=2,
    ),
    obelisk=dict(
        label="方尖碑群",
        color=(0.23, 0.22, 0.21),
        moss=False,
        obelisk=True,
        rune=True,
        shape=dict(size=1.0),
        subdiv=2,
    ),
    ore=dict(
        label="矿脉岩",
        color=(0.29, 0.28, 0.30),
        moss=False,
        ore=dict(color=(0.85, 0.55, 0.18), glow=3.0, ratio=0.22),
        shape=dict(size=0.95, squish=0.70, fbm_amp=0.28, fbm_base_freq=1.3),
        subdiv=3,
    ),
    broken_pillar=dict(
        label="断柱群",
        color=(0.24, 0.23, 0.22),
        moss=False,
        broken="pillar",
        rune=True,
        sink=0.30,
        shape=dict(size=1.0),
        subdiv=2,
    ),
    broken_arch=dict(
        label="塌拱群",
        color=(0.25, 0.24, 0.22),
        moss=False,
        broken="arch",
        rune=True,
        sink=0.25,
        shape=dict(size=1.0),
        subdiv=2,
    ),
    broken_obelisk=dict(
        label="残碑群",
        color=(0.23, 0.22, 0.21),
        moss=False,
        broken="obelisk",
        rune=True,
        sink=0.22,
        shape=dict(size=1.0),
        subdiv=2,
    ),
    ruin_base=dict(
        label="残基群",
        color=(0.24, 0.23, 0.21),
        moss=False,
        broken="base",
        rune=True,
        sink=0.18,
        shape=dict(size=1.1),
        subdiv=2,
    ),
    rubble=dict(
        label="乱石堆",
        color=(0.37, 0.35, 0.32),
        moss=False,
        broken="rubble",
        sink=0.15,
        shape=dict(size=0.9),
        subdiv=2,
    ),
    wall=dict(
        label="石墙",
        color=(0.30, 0.28, 0.26),
        moss=False,
        wall=True,
        shape=dict(size=1.0),
        subdiv=2,
    ),
    stairs=dict(
        label="石阶",
        color=(0.32, 0.30, 0.28),
        moss=False,
        stairs=True,
        shape=dict(size=0.9),
        subdiv=2,
    ),
    stone_circle=dict(
        label="石圈",
        color=(0.26, 0.25, 0.23),
        moss=False,
        stone_circle=True,
        rune=True,
        shape=dict(size=1.0),
        subdiv=2,
    ),
    gravel=dict(
        label="碎石地",
        color=(0.35, 0.33, 0.30),
        moss=False,
        gravel=True,
        # 碎石颗粒小，描边须远细于大石块，否则会被黑边吞没
        shape=dict(size=1.0, outline_rock=0.0045),
        subdiv=1,
    ),
    cliff=dict(
        label="悬崖",
        color=(0.27, 0.25, 0.30),
        moss=False,
        cliff=True,
        crystals=dict(color=(0.62, 0.42, 1.0), n=6, glow=2.5),
        shape=dict(size=1.0),
        subdiv=2,
    ),
)

PARAMS = BASE_PARAMS


# ================================================================ 噪声

def fbm(pos, octaves, lacunarity, gain):
    """多频分形布朗运动，返回约 -1~1。"""
    total = 0.0
    amp = 1.0
    freq = 1.0
    max_val = 0.0
    for _ in range(octaves):
        total += noise.noise(pos * freq) * amp
        max_val += amp
        amp *= gain
        freq *= lacunarity
    return total / max_val


# ================================================================ 顶点色 = 几何信息
# 石材是"纯色橡皮"的根因：一个材质一个常数色，几何起伏只能靠光照。
# 这里把几何本身的信息烘进顶点色乘子（导出后即 COLOR_0，不是贴图）：
#   法线朝上 → 积尘/受光，提亮；法线朝下 → 背光面，压暗；
#   块内低处 → 贴地积土，压暗；crev → 层缝/凹角 AO，压暗；
#   再叠加低频石面噪声打破平涂。总幅度钳在 ±24%（0.76~1.24），
# 因为过强的顶点色会读成"涂了迷彩"，而不是石头。

def _shade_geo(pts, faces, crev=0.0, tint="stone"):
    """按几何信息算每顶点颜色乘子。pts 为该块已摆放的世界坐标顶点。"""
    n = len(pts)
    if n == 0:
        return []
    zs = [p[2] for p in pts]
    z0, z1 = min(zs), max(zs)
    hz = max(1e-6, z1 - z0)

    # 顶点法线：面法线按面积累加（凸块/棱柱都适用，无需 bmesh）
    nx = [0.0] * n
    ny = [0.0] * n
    nz = [0.0] * n
    for f in faces:
        if len(f) < 3:
            continue
        a, b, c = pts[f[0]], pts[f[1]], pts[f[2]]
        ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
        vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
        fx = uy * vz - uz * vy
        fy = uz * vx - ux * vz
        fz = ux * vy - uy * vx
        for i in f:
            nx[i] += fx
            ny[i] += fy
            nz[i] += fz

    cols = []
    for i, p in enumerate(pts):
        ln = math.sqrt(nx[i] * nx[i] + ny[i] * ny[i] + nz[i] * nz[i])
        up = dn = 0.0
        if ln > 1e-12:
            zz = nz[i] / ln
            if zz > 0.0:
                up = zz
            else:
                dn = -zz
        t = (p[2] - z0) / hz            # 0=块底 1=块顶
        soil = 0.22 * max(0.0, 1.0 - t / 0.34)   # 贴地/块底积土
        v = 1.03 + 0.12 * up - 0.15 * dn - soil - 0.20 * crev
        pv = Vector(p)
        # 石面斑驳：中频（块内明暗团）＋高频（矿物颗粒），让平面也有石感
        v += fbm(pv * 3.2, 2, 2.0, 0.5) * 0.09
        v += fbm(pv * 8.5 + Vector((3.7, -1.9, 5.1)), 2, 2.1, 0.5) * 0.11
        if v < 0.76:
            v = 0.76
        elif v > 1.24:
            v = 1.24
        k = v - 1.0
        if tint == "moss":
            # 苔：高处偏黄绿（受光/干），凹处偏暗青（湿/背阴）
            r = v + 0.07 * k
            g = v + 0.02 * max(k, 0.0)
            b = v - 0.06 * k
        else:
            # 石：亮部偏暖（日照石色），暗部偏冷（天光背阴）
            r = v + 0.05 * k
            g = v
            b = v - 0.05 * k
        cols.append((min(1.24, max(0.76, r)), min(1.24, max(0.76, g)),
                     min(1.24, max(0.76, b)), 1.0))
    return cols


# ================================================================ 批处理（支持顶点色）

class ColoredMeshBatch:
    """同材质几何合并 + 顶点色写入（色彩噪声可随 .glb 导出为 COLOR_0）。"""

    def __init__(self):
        self.groups = {}

    def add(self, mat, verts, faces, loc=(0.0, 0.0, 0.0),
            scale=(1.0, 1.0, 1.0), rz=0.0, colors=None, crev=0.0, tint=None):
        """合并一块几何。

        crev/tint 是"几何 → 顶点色"的输入：crev=该块是否处在层缝/凹角里
        （0=凸出面，1=全凹进去），tint 选择石面/苔藓的色相分离方向。
        """
        g = self.groups.setdefault(mat.name, {"mat": mat, "verts": [], "faces": [], "colors": []})
        off = len(g["verts"])
        c, s = math.cos(rz), math.sin(rz)
        pts = []
        for v in verts:
            x = v[0] * scale[0]
            y = v[1] * scale[1]
            z = v[2] * scale[2]
            if rz:
                x, y = x * c - y * s, x * s + y * c
            pts.append((x + loc[0], y + loc[1], z + loc[2]))
        # 顶点色：外部传入 > 几何信息（顶面尘苔/底部积土/凹缝 AO/石面噪声）> 纯白
        if colors:
            cols = list(colors)
        elif mat.name in ("RK_Rock", "RK_Moss"):
            cols = _shade_geo(pts, faces, crev=crev,
                              tint=(tint or ("moss" if mat.name == "RK_Moss" else "stone")))
        else:
            cols = [(1.0, 1.0, 1.0, 1.0)] * len(pts)
        g["verts"].extend(pts)
        g["colors"].extend(cols)
        for f in faces:
            g["faces"].append(tuple(i + off for i in f))

    def flush(self):
        objs = []
        for key, g in self.groups.items():
            mesh = bpy.data.meshes.new("RK_M_" + key)
            mesh.from_pydata(g["verts"], [], g["faces"])
            mesh.update()
            # 写入顶点色层（glTF 导出为 COLOR_0）
            if g["colors"]:
                ca = mesh.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
                for i, c in enumerate(g["colors"]):
                    ca.data[i].color = c
            mesh.materials.append(g["mat"])
            obj = bpy.data.objects.new("RK_M_" + key, mesh)
            bpy.context.scene.collection.objects.link(obj)
            objs.append(obj)
        self.groups.clear()
        return objs


# ================================================================ 材质

def _add_rock_noise(mat):
    """石面程序化凹凸：低频风化裂纹 + 高频颗粒感。

    比树皮弱（石材更硬），双频 Noise 相乘 → Bump，零贴图。
    """
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    # 低频：大裂纹/风化沟壑
    noise1 = nt.nodes.new("ShaderNodeTexNoise")
    noise1.inputs["Scale"].default_value = 7.0
    noise1.inputs["Detail"].default_value = 6.0
    # 高频：表面颗粒
    noise2 = nt.nodes.new("ShaderNodeTexNoise")
    noise2.inputs["Scale"].default_value = 30.0
    noise2.inputs["Detail"].default_value = 4.0
    mix = nt.nodes.new("ShaderNodeMixRGB")
    mix.blend_type = "MULTIPLY"
    mix.inputs["Fac"].default_value = 0.5
    nt.links.new(noise1.outputs["Fac"], mix.inputs[1])
    nt.links.new(noise2.outputs["Fac"], mix.inputs[2])
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.80
    bump.inputs["Distance"].default_value = 0.035
    nt.links.new(mix.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])


def _add_moss_noise(mat):
    """苔藓程序化凹凸：蓬松叶质感，比岩石起伏大且细密。"""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    # 低频：大块蓬松起伏
    noise1 = nt.nodes.new("ShaderNodeTexNoise")
    noise1.inputs["Scale"].default_value = 5.0
    noise1.inputs["Detail"].default_value = 4.0
    # 高频：细密叶颗粒
    noise2 = nt.nodes.new("ShaderNodeTexNoise")
    noise2.inputs["Scale"].default_value = 22.0
    noise2.inputs["Detail"].default_value = 6.0
    mix = nt.nodes.new("ShaderNodeMixRGB")
    mix.blend_type = "ADD"
    mix.inputs["Fac"].default_value = 0.6
    nt.links.new(noise1.outputs["Fac"], mix.inputs[1])
    nt.links.new(noise2.outputs["Fac"], mix.inputs[2])
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.7
    bump.inputs["Distance"].default_value = 0.04
    nt.links.new(mix.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])


def _enhance_crystal(mat, glow_strength):
    """晶簇增强：Fresnel 边缘发光 + 内部渐变 + 微透明。"""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")

    # Fresnel：边缘更亮，内部较暗（晶体折射感）
    layer_w = nt.nodes.new("ShaderNodeLayerWeight")
    layer_w.inputs["Blend"].default_value = 0.35

    # 内部发光渐变（噪声调制，避免均匀死板）
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 3.0
    noise.inputs["Detail"].default_value = 4.0
    noise_ramp = nt.nodes.new("ShaderNodeValToRGB")
    noise_ramp.color_ramp.elements[0].position = 0.3
    noise_ramp.color_ramp.elements[1].position = 0.8
    nt.links.new(noise.outputs["Fac"], noise_ramp.inputs["Fac"])

    # Fresnel * 噪声渐变
    grad = nt.nodes.new("ShaderNodeMixRGB")
    grad.blend_type = "MULTIPLY"
    grad.inputs["Fac"].default_value = 1.0
    nt.links.new(layer_w.outputs["Fresnel"], grad.inputs[1])
    nt.links.new(noise_ramp.outputs["Color"], grad.inputs[2])

    # 发光强度调制
    emit_mix = nt.nodes.new("ShaderNodeMixRGB")
    emit_mix.blend_type = "MULTIPLY"
    emit_mix.inputs["Fac"].default_value = 1.0
    cc = bsdf.inputs["Base Color"].default_value
    emit_mix.inputs[1].default_value = cc
    nt.links.new(grad.outputs["Color"], emit_mix.inputs[2])
    # 渐变喂给 Base Color（晶体折射感），Emission 走纯色：节点驱动的 Emission Color
    # 在 glTF 导出时退化成 (1,1,1)，会把晶簇变成白色亮块
    nt.links.new(emit_mix.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Emission Color"].default_value = cc
    bsdf.inputs["Emission Strength"].default_value = min(glow_strength, 1.0)

    # 微透明（晶体感）
    bsdf.inputs["Transmission Weight"].default_value = 0.15
    bsdf.inputs["IOR"].default_value = 1.4


def _enhance_ore(mat, glow_strength):
    """矿脉增强：Fresnel 边缘增亮 + 轻微 Base Color 变化，避免过曝失真。"""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")

    # Fresnel：边缘更亮，模拟矿脉反光
    layer_w = nt.nodes.new("ShaderNodeLayerWeight")
    layer_w.inputs["Blend"].default_value = 0.3

    # 轻微调制 Base Color（矿脉颜色深浅变化）
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 2.0
    noise.inputs["Detail"].default_value = 4.0
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.3
    ramp.color_ramp.elements[0].color = (0.85, 0.85, 0.85, 1.0)
    ramp.color_ramp.elements[1].position = 0.7
    ramp.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)
    nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])

    oc = bsdf.inputs["Base Color"].default_value
    col_mix = nt.nodes.new("ShaderNodeMixRGB")
    col_mix.blend_type = "MULTIPLY"
    col_mix.inputs["Fac"].default_value = 1.0
    col_mix.inputs[1].default_value = oc
    nt.links.new(ramp.outputs["Color"], col_mix.inputs[2])
    nt.links.new(col_mix.outputs["Color"], bsdf.inputs["Base Color"])

    # Emission：纯基色 + 强度上限 1.0（节点驱动的 Emission Color 导出会退化成白色）
    bsdf.inputs["Emission Color"].default_value = oc
    bsdf.inputs["Emission Strength"].default_value = min(glow_strength * 0.6, 1.0)


def _add_vcol_mul(mat):
    """材质：顶点色 × 本色 → 对比度拉伸（色彩噪声，随 glb 导出为 COLOR_0）。"""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    vcol = nt.nodes.new("ShaderNodeVertexColor")
    vcol.layer_name = "Col"
    mul = nt.nodes.new("ShaderNodeMixRGB")
    mul.blend_type = "MULTIPLY"
    mul.inputs["Fac"].default_value = 1.0
    # 原 Base Color 输入到 Color2，顶点色输入到 Color1
    orig_color = bsdf.inputs["Base Color"].default_value
    mul.inputs[2].default_value = orig_color
    nt.links.new(vcol.outputs["Color"], mul.inputs[1])
    # 对比度拉伸：暗部压暗、亮部提亮，远视角小物件也清晰可辨
    contrast = nt.nodes.new("ShaderNodeBrightContrast")
    contrast.inputs["Bright"].default_value = 0.02
    contrast.inputs["Contrast"].default_value = 0.18
    nt.links.new(mul.outputs["Color"], contrast.inputs["Color"])
    nt.links.new(contrast.outputs["Color"], bsdf.inputs["Base Color"])


def build_materials(v):
    # 基色整体加深 13%：压低暗部基准，配合对比拉伸让亮部更突出
    c = tuple(x * 0.87 for x in v["color"])
    mats = dict(
        rock=gt.make_mat("RK_Rock", c, 0.92),
        # 苔藓提高饱和度：与灰岩形成更鲜明的色彩对比
        moss=gt.make_mat("RK_Moss", (0.24, 0.46, 0.13), 0.85),
        ground=gt.make_mat("RK_Ground", (0.30, 0.32, 0.19), 0.95),
    )
    _add_rock_noise(mats["rock"])
    _add_vcol_mul(mats["rock"])
    _add_moss_noise(mats["moss"])
    # 苔藓也接顶点色：否则整片苔是同一个绿，贴在凹凸石面上像绿色塑料布
    _add_vcol_mul(mats["moss"])
    if v.get("rune"):
        # 符文双材质：带级发光（_rune_band 决定哪条带亮）
        # 发光带：幽蓝青基色本体 + 自发光上限 1.0（>1 经 ACES 必然洗成白斑）
        mats["rune_glow"] = gt.make_mat("RK_RuneGlow", (0.08, 0.36, 0.44), 0.45,
                                        emission=(0.28, 0.82, 0.92),
                                        emission_strength=1.0)
        # 惰性带：哑光黑曜刻痕，风化失效的符文（神秘感来源）
        mats["rune_dead"] = gt.make_mat("RK_RuneDead", (0.045, 0.05, 0.06), 0.95)
    # 描边材质（复用 game_tree 的纯黑 emission）
    outline = gt.make_mat("RK_Outline", (0.02, 0.02, 0.02, 1.0), rough=1.0,
                          emission=(0.02, 0.02, 0.02, 1.0), emission_strength=1.0)
    outline.use_backface_culling = True
    mats["outline"] = outline
    if v.get("crystals"):
        cc = v["crystals"]["color"]
        mats["crystal"] = gt.make_mat("RK_Crystal", cc, 0.25,
                                      emission=cc, emission_strength=v["crystals"]["glow"])
        _enhance_crystal(mats["crystal"], v["crystals"]["glow"])
    if v.get("ore"):
        oc = v["ore"]["color"]
        mats["ore"] = gt.make_mat("RK_Ore", oc, 0.35,
                                  emission=oc, emission_strength=v["ore"]["glow"])
        _enhance_ore(mats["ore"], v["ore"]["glow"])
    return mats


# ================================================================ 几何

def _displace_icosphere(rng, params):
    """icosphere + 差异风化位移 + 断口切面 + 上下压扁 + 随机倾斜。

    差异风化是关键：位移振幅按法线朝向调制 —— 朝上的面蚀得更狠（顶面还
    叠一层高频细蚀），朝下的面往里收被"坐实"。原版只做法线 fBm 再压扁，
    顶面必然是一圈等高平滑鼓包，30m 外就是一块馒头/纸片。
    facet=n 再用 n 个随机半空间劈出平面断面（采石/断口读法，零额外三角）。
    """
    verts0, faces0 = gt.icosphere_geo(subdiv=params["subdiv"])
    n_off = Vector((rng.uniform(0, 100), rng.uniform(0, 100), rng.uniform(0, 100)))
    n_off2 = Vector((rng.uniform(0, 100), rng.uniform(0, 100), rng.uniform(0, 100)))
    freq = params["fbm_base_freq"]
    amp = params["fbm_amp"]
    sq = params["squish"]
    weather = params.get("weather", 1.0)

    verts = []
    for v in verts0:
        n = Vector(v).normalized()
        d = fbm(n * freq + n_off, params["fbm_octaves"],
                params["fbm_lacunarity"], params["fbm_gain"])
        up = max(0.0, n.z)
        dn = max(0.0, -n.z)
        mod = 1.0 + weather * (0.75 * up - 0.55 * dn)
        r = 1.0 + d * amp * mod
        # 顶面高频细蚀：大鼓包上再啃一层，顶面不再接近水平
        d2 = fbm(n * (freq * 3.6) + n_off2, 2, 2.0, 0.5)
        r += d2 * amp * 0.45 * up * weather
        co = n * r
        co.z *= sq
        verts.append(co)

    n_facets = params.get("facets", 2)
    if n_facets > 0:
        verts = _facet_cut(verts, rng, n_cuts=n_facets,
                           reach=params.get("facet_reach", 0.86),
                           flat_z=params.get("facet_flat_z", 0.42))

    # 随机倾斜（绕水平轴微转）+ 绕 z 旋转
    tilt = rng.uniform(-0.14, 0.14)
    axis = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0.0))
    if axis.length < 1e-6:
        axis = Vector((1, 0, 0))
    axis.normalize()
    q = Quaternion(axis, tilt)
    verts = [tuple(q @ Vector(co)) for co in verts]
    return verts, faces0


def add_moss_patches(rng, mats, mesh, verts, faces, size, n_patches=14):
    """在朝上的面上贴苔藓扁球（贴合表面，不悬浮）。"""
    bm = bmesh.new()
    bv = [bm.verts.new(tuple(co)) for co in verts]
    for f in faces:
        bm.faces.new([bv[i] for i in f])
    bm.normal_update()
    bm.faces.ensure_lookup_table()

    up_faces = [f for f in bm.faces if f.normal.z > 0.35]
    if not up_faces:
        bm.free()
        return
    for _ in range(n_patches):
        f = rng.choice(up_faces)
        # 三角形内随机重心坐标
        u, w = rng.random(), rng.random()
        if u + w > 1.0:
            u, w = 1.0 - u, 1.0 - w
        v = 1.0 - u - w
        pt = f.verts[0].co * u + f.verts[1].co * v + f.verts[2].co * w
        loc = pt + f.normal * 0.015 * size
        r = rng.uniform(0.04, 0.10) * size
        gt.add_sphere(mesh, mats["moss"], tuple(loc),
                      (r, r, r * rng.uniform(0.28, 0.48)), lat=4, lon=6)
    bm.free()


def _slab_geo(w, d, h):
    """板岩层/台阶板：带断口的厚板（委托 _box_geo，索引约定不变）。"""
    return _box_geo(w, d, h)


# 当前构建的随机源：让每一块砌块就地长出断口，而不必逐个改调用点。
_PRISM_RNG = None


def _set_rng(rng):
    global _PRISM_RNG
    _PRISM_RNG = rng


def _prism_geo(rng, w, d, h, n_sides=5, bot_scale=1.0, top_scale=1.0,
               rough=0.09, cap_jitter=0.16, mid_bulge=0.0):
    """不规则截面棱柱：砌块 / 碎石 / 板层的统一几何。

    与轴对齐盒体的结构性差别（都是换轮廓，不是加细分）：
      bot_scale / top_scale —— 上下环横向内收：收分、层间台阶、层缝阴影线；
      rough —— 每一段轮廓半径随机内收/外凸：断面折线、缺角；
      cap_jitter —— 顶面逐顶点高差：顶面不再是一张平板（"平顶纸箱"根因）；
      mid_bulge —— 中环外凸：柱身微凸肚、砌块棱边隆起。

    返回 (verts, faces)，中心在原点，z ∈ [-h/2, +h/2]，绕序朝外。
    n_sides=4 时顶点顺序与 _box_geo 完全一致（0-3 底环、4-7 顶环），
    上层里按索引改顶点的老写法不会失效。
    """
    hw, hd, hh = w * 0.5, d * 0.5, h * 0.5
    if n_sides == 4:
        dirs = [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)]
    else:
        phase = rng.uniform(0.0, 6.283)
        dirs = []
        for i in range(n_sides):
            a = phase + 2.0 * math.pi * i / n_sides
            dirs.append((math.cos(a), math.sin(a)))
    rad = [1.0 + rng.uniform(-rough, rough) for _ in range(n_sides)]

    rings = [(bot_scale, -hh, 0.15)]
    if mid_bulge > 0.0:
        rings.append((1.0 + mid_bulge, 0.0, 0.30))
    rings.append((top_scale, hh, 1.0))

    verts = []
    starts = []
    for (sc, zc, jit) in rings:
        starts.append(len(verts))
        for i in range(n_sides):
            dx, dy = dirs[i]
            rr = rad[i] * sc
            z = zc + rng.uniform(-cap_jitter, cap_jitter) * hh * jit
            verts.append((dx * hw * rr, dy * hd * rr, z))

    faces = []
    for k in range(len(rings) - 1):
        b0, b1 = starts[k], starts[k + 1]
        for i in range(n_sides):
            j = (i + 1) % n_sides
            faces.append((b0 + i, b0 + j, b1 + j, b1 + i))
    top, bot = starts[-1], starts[0]
    faces.append(tuple(top + i for i in range(n_sides)))              # 顶盖 +Z
    faces.append(tuple(bot + i for i in range(n_sides - 1, -1, -1)))  # 底盖 -Z
    return verts, faces


def _facet_cut(verts, rng, n_cuts=3, reach=0.80, flat_z=0.35):
    """断口：用几个随机半空间把石块"劈"出平面断面。

    顶点被推到平面另一侧即投影到平面上 → 出现成片的平面与锐利棱线，
    这是"被凿开/断裂"的读法，而且零额外三角（只是移动顶点）。
    flat_z 压低切面法线的竖直分量，使断面多为竖直劈裂面（采石/断裂面）。
    reach 为该方向最大跨度的比例（0.92=只崩角，0.80=削掉两成轮廓）。
    """
    pts = [list(v) for v in verts]
    for _ in range(n_cuts):
        nx = rng.uniform(-1.0, 1.0)
        ny = rng.uniform(-1.0, 1.0)
        nzv = rng.uniform(-flat_z, flat_z)
        ln = math.sqrt(nx * nx + ny * ny + nzv * nzv)
        if ln < 1e-6:
            continue
        nx, ny, nzv = nx / ln, ny / ln, nzv / ln
        ext = 0.0
        for p in pts:
            t = p[0] * nx + p[1] * ny + p[2] * nzv
            if abs(t) > ext:
                ext = abs(t)
        if ext < 1e-6:
            continue
        d = reach * rng.uniform(0.94, 1.04) * ext
        for p in pts:
            t = p[0] * nx + p[1] * ny + p[2] * nzv
            if t > d:
                k = t - d
                p[0] -= nx * k
                p[1] -= ny * k
                p[2] -= nzv * k
    return [tuple(p) for p in pts]


def _box_geo(w, d, h, chip=1.0, n_sides=4):
    """砌块。默认已经不是"轴对齐盒"，而是带收分/缺角/凹凸顶的棱柱。

    chip=0 → 退回纯盒体（符文笔画等需要精确棱角的小件）。
    """
    rng = _PRISM_RNG
    if rng is not None and chip > 0.0:
        return _prism_geo(
            rng, w, d, h, n_sides=n_sides,
            bot_scale=1.0 + rng.uniform(-0.05, 0.01) * chip,
            top_scale=1.0 - rng.uniform(0.04, 0.12) * chip,
            rough=0.07 * chip, cap_jitter=0.12 * chip)
    hw, hd, hh = w / 2, d / 2, h / 2
    verts = [
        (-hw, -hd, -hh), (hw, -hd, -hh), (hw, hd, -hh), (-hw, hd, -hh),
        (-hw, -hd, hh), (hw, -hd, hh), (hw, hd, hh), (-hw, hd, hh),
    ]
    faces = [
        (4, 5, 6, 7),   # 顶面（法线朝上）
        (3, 2, 1, 0),   # 底面（法线朝下）
        (0, 1, 5, 4),   # 前侧（法线朝前）
        (1, 2, 6, 5),   # 右侧（法线朝右）
        (2, 3, 7, 6),   # 后侧（法线朝后）
        (3, 0, 4, 7),   # 左侧（法线朝左）
    ]
    return verts, faces


def make_wall(rng, mats, mesh, params):
    """石墙：层砌块石 —— 逐块收分/前后错面/墙冠缺石，墙脚塌落碎块。

    旧版每块都是同尺寸轴对齐盒、层高一致、立面完全齐平 → 一整面"带横条纹
    的纸箱"。现在每块走 _prism_geo：上下环比不同（收分 + 层缝阴影线）、
    轮廓半径随机（缺角）、顶面逐顶点起伏（墙冠参差），顶层 22% 石块直接缺失。
    """
    size = params["size"]
    n_layers = rng.randint(3, 5)
    n_stones = rng.randint(4, 7)  # 每层石块数

    wall_len = size * rng.uniform(1.8, 2.5)  # 墙总长
    wall_h = size * rng.uniform(0.8, 1.2)    # 墙总高
    wall_t = size * rng.uniform(0.30, 0.44)  # 墙厚（加厚：立面才有进深可读）

    # 微弯曲：墙中心线沿 z 轴有轻微 S 形
    bend_amp = size * rng.uniform(0.05, 0.15)

    z = 0.0
    for layer in range(n_layers):
        layer_h = wall_h / n_layers * rng.uniform(0.85, 1.15)
        top_course = (layer == n_layers - 1)
        # 每层石块
        x_cursor = -wall_len / 2
        for si in range(n_stones):
            sw = wall_len / n_stones * rng.uniform(0.75, 1.25)
            # 缺石：顶层 22% / 下层 7% —— 墙冠不齐、墙身有洞
            if rng.random() < (0.22 if top_course else 0.07):
                x_cursor += sw
                continue
            sh = layer_h * rng.uniform(0.9, 1.1)
            if top_course and rng.random() < 0.5:
                sh *= rng.uniform(0.35, 0.80)   # 残存矮块 → 墙冠参差
            sd = wall_t * rng.uniform(0.90, 1.10)

            # 每块沿墙厚方向随机前后错动：立面不再是同一张平板
            dy = rng.uniform(-0.18, 0.18) * wall_t
            cx = x_cursor + sw / 2
            cz = z + sh / 2
            cy = bend_amp * math.sin(cx / wall_len * math.pi) + dy

            n_sides = 5 if rng.random() < 0.45 else 4
            verts, faces = _prism_geo(
                rng, sw * rng.uniform(0.94, 0.99), sd, sh, n_sides=n_sides,
                bot_scale=rng.uniform(0.94, 1.0),
                top_scale=rng.uniform(0.84, 0.96),
                rough=0.10, cap_jitter=0.18)
            # 墙端与内凹的石块压暗：顶点色里就直接读成"缝"
            crev = 0.55 if (si == 0 or si == n_stones - 1) else rng.uniform(0.0, 0.3)
            mesh.add(mats["rock"], verts, faces, loc=(cx, cy, cz), crev=crev)
            x_cursor += sw * rng.uniform(0.98, 1.02)

        z += layer_h * rng.uniform(0.86, 0.94)

    # 墙脚塌落碎块：塌下来的砌石才让这面墙读成"废墟"而不是"新砌的墙"
    for _ in range(rng.randint(3, 6)):
        s = size * rng.uniform(0.07, 0.15)
        verts, faces = _prism_geo(
            rng, s * rng.uniform(1.0, 1.7), s * rng.uniform(0.8, 1.2),
            s * rng.uniform(0.45, 0.85), n_sides=4,
            bot_scale=0.95, top_scale=rng.uniform(0.70, 0.90),
            rough=0.14, cap_jitter=0.25)
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0, 0.5))
        side = rng.choice((-1, 1))
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(rng.uniform(-wall_len * 0.55, wall_len * 0.55),
                          side * (wall_t * 0.5 + s * rng.uniform(0.4, 1.6)),
                          s * 0.45),
                     sink=s * 0.25)


def make_stairs(rng, mats, mesh, params):
    """石阶：5~7 级实心阶梯 —— 每级从本级前缘一直实到梯尾（连续踏面），
    两侧包长条颊石，踏面前沿磨圆、1~2 级断角崩缺。

    旧版每级是独立薄板、按 0.72–0.88 系数重叠前进，渲染成"几块石板互相
    错位悬空"，读不出楼梯。实心做法：第 i 级的块体底面从 z=0 起、进深到
    梯尾，前缘对齐 i*tread —— 踏面自然连续，侧面看是一条完整梯身。
    """
    size = params["size"]
    n_steps = rng.randint(5, 7)
    flight_w = size * rng.uniform(1.85, 2.30)     # 阶宽（x）
    tread = size * rng.uniform(0.30, 0.38)        # 踏面进深（y）
    riser = size * rng.uniform(0.16, 0.22)        # 踢面高（z）
    flight_d = tread * n_steps

    # 两侧颊石：包住整段梯身，侧面才读得出"被切出来的梯道"
    for side in (-1, 1):
        cw = size * rng.uniform(0.11, 0.16)
        ch = riser * n_steps * rng.uniform(0.45, 0.62)
        verts, faces = _prism_geo(
            rng, cw, flight_d * 1.03, ch, n_sides=4,
            bot_scale=rng.uniform(1.02, 1.08), top_scale=rng.uniform(0.86, 0.95),
            rough=0.08, cap_jitter=0.14)
        mesh.add(mats["rock"], verts, faces,
                 loc=(side * (flight_w / 2 + cw * 0.42), 0.0, ch / 2),
                 crev=0.30)

    # 梯身：第 i 级 = 高 (i+1)*riser、进深到梯尾的实心块
    for i in range(n_steps):
        z_top = (i + 1) * riser
        d_back = flight_d - i * tread
        verts, faces = _prism_geo(
            rng, flight_w * rng.uniform(0.985, 1.0), d_back, z_top, n_sides=4,
            bot_scale=rng.uniform(0.99, 1.01), top_scale=rng.uniform(0.995, 1.01),
            rough=0.03, cap_jitter=0.06)
        # 踏面前沿磨圆：把前缘两个上顶点往下压 8~18 mm（走出来的圆倒角）
        wear = min(0.018 * size, riser * 0.16)
        for vi, co in enumerate(verts):
            if co[2] > z_top * 0.5 and co[1] < 0:
                verts[vi] = (co[0], co[1], co[2] - wear * rng.uniform(0.6, 1.4))
        # 断角：随机一级前缘一侧崩掉一块
        if i in (1, 2, 3) and rng.random() < 0.30:
            vi = rng.choice([4, 5, 6, 7])
            verts[vi] = (verts[vi][0] * rng.uniform(0.80, 0.92),
                         verts[vi][1] * rng.uniform(0.80, 0.92),
                         verts[vi][2] - riser * rng.uniform(0.30, 0.60))
        mesh.add(mats["rock"], verts, faces,
                 loc=(0.0, i * tread / 2.0, z_top / 2.0),
                 crev=0.10 + 0.06 * i)

    # 梯脚散落碎块
    for _ in range(rng.randint(1, 3)):
        s = size * rng.uniform(0.06, 0.12)
        verts, faces = _prism_geo(rng, s * 1.3, s, s * 0.7, n_sides=4,
                                  bot_scale=0.95, top_scale=rng.uniform(0.70, 0.88),
                                  rough=0.14, cap_jitter=0.22)
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0, 0.5))
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(rng.uniform(-flight_w * 0.7, flight_w * 0.7),
                          -flight_d * rng.uniform(0.55, 0.85), s * 0.4),
                     sink=s * 0.25)


def make_stone_circle(rng, mats, mesh, params):
    """石圈：6~10 块有厚度的立石围成环形（面朝圆心）+ 2~3 块倒塌石。

    旧版立石径向厚度只有 size*0.12–0.20、切向宽 size*0.20–0.34，高却 0.9–1.5
    → 又高又薄的"纸板立牌"。现在厚度 0.26–0.40、面宽 0.55–0.95（宽:厚 ≈ 2:1），
    顶面斜断口、底部半埋，另加倒塌的横石，读作真正的巨石圈。
    """
    size = params["size"]
    n_stones = rng.randint(6, 10)
    radius = size * rng.uniform(1.0, 1.5)
    glow_ratio = rng.uniform(0.3, 0.5)

    band_flags = [rng.random() < 0.45 for _ in range(n_stones)]
    if not any(band_flags):
        band_flags[rng.randrange(n_stones)] = True
    glow_flags = [rng.random() < glow_ratio for _ in range(n_stones)]
    if not any(b and g for b, g in zip(band_flags, glow_flags)):
        glow_flags[band_flags.index(True)] = True

    for i in range(n_stones):
        a = 2.0 * math.pi * i / n_stones + rng.uniform(-0.13, 0.13)
        cx = math.cos(a) * radius
        cy = math.sin(a) * radius

        # 径向厚度（x）/ 切向面宽（y）/ 高：厚度明显加厚，宽厚比 ≈ 2:1
        sw = size * rng.uniform(0.26, 0.40)
        sd = size * rng.uniform(0.55, 0.95)
        sh = size * rng.uniform(1.05, 1.85)

        yaw = a + rng.uniform(-0.22, 0.22)
        tilt_angle = rng.uniform(0.03, 0.16)
        tilt_axis = Vector((math.sin(a), -math.cos(a), 0))
        tilt_q = Quaternion(tilt_axis, tilt_angle)
        c, s = math.cos(yaw), math.sin(yaw)

        def xf(v, tilt_q=tilt_q, c=c, s=s):
            v = tilt_q @ Vector(v)
            return (v.x * c - v.y * s, v.x * s + v.y * c, v.z)

        t_sc = rng.uniform(0.62, 0.84)
        n_sides = rng.choice((5, 6, 6, 7))
        verts, faces = _prism_geo(
            rng, sw, sd, sh, n_sides=n_sides,
            bot_scale=rng.uniform(1.02, 1.08), top_scale=t_sc,
            rough=0.08, cap_jitter=0.16)
        # 顶面斜断口：砸掉一个顶环顶点 → 斜切石顶
        if rng.random() < 0.7:
            vi = len(verts) - 1 - rng.randrange(n_sides)
            verts[vi] = (verts[vi][0] * rng.uniform(0.70, 0.90),
                         verts[vi][1] * rng.uniform(0.70, 0.90),
                         verts[vi][2] - sh * rng.uniform(0.10, 0.26))
        # 侧面崩口：随机一个腰环顶点内收
        if rng.random() < 0.55:
            vi = rng.randrange(n_sides, min(len(verts), 2 * n_sides))
            verts[vi] = (verts[vi][0] * rng.uniform(0.88, 0.96),
                         verts[vi][1] * rng.uniform(0.88, 0.96), verts[vi][2])

        sink = size * rng.uniform(0.06, 0.18)
        loc = (cx, cy, -sink + sh / 2)
        mesh.add(mats["rock"], [xf(v) for v in verts], faces, loc=loc, crev=0.10)

        if band_flags[i]:
            nl = Vector((1.0, 0.0, 0.0))
            face_x = sw * 0.5 * (1.0 - (1.0 - t_sc) * 0.10)
            cl = nl * (face_x + 0.002) + Vector((0.0, 0.0, sh * rng.uniform(0.02, 0.22)))
            _rune_band(rng, mesh, mats, Vector(loc) + Vector(xf(cl)), Vector(xf(nl)),
                       sd * 0.62, sh * 0.26, 3, 3, glow=glow_flags[i],
                       up_hint=Vector(xf(Vector((0.0, 0.0, 1.0)))))

    # 倒塌石：2~3 块横躺在圈内/圈边（真实巨石圈一定有倒的）
    for _ in range(rng.randint(2, 3)):
        a = rng.uniform(0.0, 6.283)
        r = radius * rng.uniform(0.55, 1.10)
        lw = size * rng.uniform(0.55, 0.95)
        lh = size * rng.uniform(0.22, 0.32)
        lt = size * rng.uniform(0.26, 0.38)
        verts, faces = _prism_geo(
            rng, lw, lt, lh, n_sides=rng.choice((5, 6)),
            bot_scale=rng.uniform(0.96, 1.02), top_scale=rng.uniform(0.80, 0.92),
            rough=0.10, cap_jitter=0.20)
        xf2 = _piece_xform(rng, yaw=rng.uniform(0.0, 6.283), tilt=rng.uniform(0.05, 0.28))
        _place_piece(mesh, mats["rock"], verts, faces, xf2,
                     loc=(math.cos(a) * r, math.sin(a) * r, lh * 0.5),
                     sink=lh * 0.22)


def make_shale(rng, mats, mesh, params):
    """板岩：4~6 层片岩叠压 —— 层间内收留缝、层缝压暗、顶层崩落薄片。

    旧版 3~5 块同尺寸 slab 直接摞起来，层与层几乎无缝、每层都是同一个轴对齐
    立方 → 一块带横线的方砖（全模型只有 36 三角）。现在每层是单独收分的
    棱柱：底环比顶环更窄，层与层之间自然出现一圈凹缝（顶点色再压暗），
    层数/边数/偏心都不同，顶层还散落几块崩下来的薄片。
    """
    size = params["size"]
    n_layers = rng.randint(4, 6)
    z = 0.0
    for i in range(n_layers):
        h = rng.uniform(0.10, 0.20) * size
        w = size * rng.uniform(0.85, 1.15)
        d = size * rng.uniform(0.65, 1.00)
        n_sides = rng.choice((5, 6, 6, 7))
        # 底环窄、顶环宽 → 每层自带一圈层缝阴影线（这就是"层理"的读法）
        verts, faces = _prism_geo(
            rng, w, d, h, n_sides=n_sides,
            bot_scale=rng.uniform(0.82, 0.90),
            top_scale=rng.uniform(0.90, 0.98),
            rough=0.10, cap_jitter=0.30)

        off = (rng.uniform(-0.10, 0.10) * size,
               rng.uniform(-0.10, 0.10) * size,
               z)
        rz = rng.uniform(-0.14, 0.14)
        mesh.add(mats["rock"], verts, faces, loc=off, rz=rz, crev=0.55)
        z += h * rng.uniform(0.78, 0.88)  # 层间留缝，不再高度重叠

    # 顶层崩落的薄片：板岩的碎屑仍是"片"，所以保留扁平但一定要有厚度
    for _ in range(rng.randint(1, 3)):
        h = size * rng.uniform(0.04, 0.09)
        verts, faces = _prism_geo(
            rng, size * rng.uniform(0.18, 0.40), size * rng.uniform(0.14, 0.30),
            h, n_sides=rng.choice((4, 5)),
            bot_scale=0.92, top_scale=rng.uniform(0.72, 0.90),
            rough=0.13, cap_jitter=0.30)
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283),
                          tilt=rng.uniform(0, 0.35))
        ang, dist = rng.uniform(0, 6.283), size * rng.uniform(0.35, 0.75)
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(math.cos(ang) * dist, math.sin(ang) * dist,
                          z + h * 0.5),
                     sink=h * 0.2)


# ================================================================ 晶簇岩

def _orient_octa(normal):
    """八面体顶点旋转，使其长轴(z)沿 normal 方向。"""
    verts, faces = gt.octa_geo()
    nrm = Vector(normal).normalized()
    if abs(nrm.z) > 0.999:
        return verts, faces
    axis = Vector((0, 0, 1)).cross(nrm)
    if axis.length < 1e-6:
        axis = Vector((1, 0, 0))
    axis.normalize()
    angle = math.acos(max(-1.0, min(1.0, nrm.z)))
    q = Quaternion(axis, angle)
    verts = [tuple(q @ Vector(v)) for v in verts]
    return verts, faces


def add_crystals(rng, mats, mesh, verts, faces, size, spec):
    """在岩石表面散布发光八面体晶体簇（簇状分布，相邻晶体聚集）。"""
    bm = bmesh.new()
    bv = [bm.verts.new(tuple(co)) for co in verts]
    for f in faces:
        bm.faces.new([bv[i] for i in f])
    bm.normal_update()
    bm.faces.ensure_lookup_table()

    n = spec["n"]
    faces_list = list(bm.faces)
    n_clusters = max(1, n // rng.randint(3, 5))  # 每簇 3~5 个晶体

    for _ in range(n_clusters):
        # 选簇中心面
        center_f = rng.choice(faces_list)
        center_pt = center_f.calc_center_median()
        center_nrm = center_f.normal

        # 簇内晶体数量
        cluster_size = rng.randint(3, 5)
        for _ in range(cluster_size):
            # 在簇中心附近找相邻面
            f = rng.choice(faces_list)
            if len(f.verts) == 3:
                u, w = rng.random(), rng.random()
                if u + w > 1.0:
                    u, w = 1.0 - u, 1.0 - w
                v2 = 1.0 - u - w
                pt = f.verts[0].co * u + f.verts[1].co * v2 + f.verts[2].co * w
            else:
                pt = f.calc_center_median()

            # 限制在簇中心半径内
            dist = (pt - center_pt).length
            max_r = size * rng.uniform(0.25, 0.40)
            if dist > max_r:
                # 拉向簇中心
                pt = center_pt + (pt - center_pt).normalized() * max_r

            nrm = f.normal
            s = rng.uniform(0.10, 0.22) * size
            loc = pt + nrm * s * 0.40  # 更突出表面
            cverts, cfaces = _orient_octa(nrm)
            mesh.add(mats["crystal"], cverts, cfaces,
                     loc=tuple(loc),
                     scale=(s, s, s * rng.uniform(2.5, 4.5)))
    bm.free()
    return n


# ================================================================ 卵石堆

def make_pebble_cluster(rng, mats, mesh, params):
    """卵石堆：中心大石 + 周围小石自然滚落堆积，有分层和嵌入感。

    每块石头单独调 squish/断面：旧版所有石头共用一套压扁参数（0.72 且顶面
    被 fBm 抹平），远看是一堆平顶薄片。现在小石更接近球/多面体，并带断口。
    """
    size = params["size"]
    n = rng.randint(6, 10)
    # 中心大石
    pc = dict(params)
    pc["squish"] = rng.uniform(0.76, 0.90)
    pc["facets"] = rng.choice((2, 2, 3))
    pc["facet_reach"] = rng.uniform(0.82, 0.92)
    verts, faces = _displace_icosphere(rng, pc)
    s0 = size * rng.uniform(1.0, 1.15)
    mesh.add(mats["rock"], verts, faces, scale=(s0, s0, s0))

    # 已放置卵石的位置列表（用于碰撞避让）
    placed = [(0, 0, 0, s0 * 0.5)]  # (x, y, z, radius_approx)

    for _ in range(n - 1):
        p2 = dict(params)
        p2["squish"] = rng.uniform(0.86, 1.06)      # 小石不该是薄饼
        p2["facets"] = rng.choice((0, 1, 2))
        p2["facet_reach"] = rng.uniform(0.84, 0.94)
        verts, faces = _displace_icosphere(rng, p2)
        s = size * rng.uniform(0.22, 0.50)

        # 分层放置：底层（z小）和上层（z大）交替
        layer = rng.choice([0, 1, 2])  # 0=底层滚落, 1=中层卡住, 2=上层堆叠
        if layer == 0:
            # 底层滚落：更远的距离，贴近地面
            a = rng.uniform(0, 6.283)
            d = size * rng.uniform(0.70, 1.30)
            x, y = math.cos(a) * d, math.sin(a) * d
            z = size * rng.uniform(0.05, 0.25)  # 半埋在地面
        elif layer == 1:
            # 中层卡住：在中大石侧面卡着
            a = rng.uniform(0, 6.283)
            d = size * rng.uniform(0.55, 0.85)
            x, y = math.cos(a) * d, math.sin(a) * d
            z = size * rng.uniform(0.30, 0.60)
        else:
            # 上层堆叠：在中心石顶部
            a = rng.uniform(0, 6.283)
            d = size * rng.uniform(0.10, 0.40)
            x, y = math.cos(a) * d, math.sin(a) * d
            z = size * rng.uniform(0.75, 1.10)

        # 随机倾斜（滚落感）
        tilt_axis = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)).normalized()
        tilt_q = Quaternion(tilt_axis, rng.uniform(-0.45, 0.45))
        rmat = tilt_q.to_matrix()
        rv = [tuple(rmat @ Vector(v)) for v in verts]

        mesh.add(mats["rock"], rv, faces, loc=(x, y, z), scale=(s, s, s))
        placed.append((x, y, z, s * 0.45))


# ================================================================ 石柱群

def _piece_xform(rng, yaw=0.0, tilt=0.0):
    """构件旋转：绕随机水平轴倾斜 → yaw 转向。返回点变换函数。

    构件顶点与符文带锚点共用同一变换，保证符文随构件倾斜/转向。
    """
    q = Quaternion((1, 0, 0), 0.0)
    if tilt:
        axis = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0.0))
        if axis.length < 1e-6:
            axis = Vector((1, 0, 0))
        axis.normalize()
        q = Quaternion(axis, tilt)
    c, s = math.cos(yaw), math.sin(yaw)

    def xf(v):
        v = q @ Vector(v)
        return (v.x * c - v.y * s, v.x * s + v.y * c, v.z)

    return xf


def _place_piece(mesh, mat, verts, faces, xf, loc=(0.0, 0.0, 0.0), sink=0.0):
    """摆放构件：变换顶点 + 平移下沉（半埋感）。"""
    mesh.add(mat, [xf(v) for v in verts], faces,
             loc=(loc[0], loc[1], loc[2] - sink))


def _column_geo(rng, size, h_full, break_ratio=None):
    """棱柱石柱：底粗顶细 + 柱身微凸（收分/entasis），顶部是断口斜面。

    break_ratio=None 完整柱；否则按比例截断。
    返回 (verts, faces, r_base, r_top, n_sides)，原点=底面中心、z 向上。
    """
    r_base = size * rng.uniform(0.18, 0.25)
    r_top = r_base * rng.uniform(0.74, 0.86)
    n_sides = rng.randint(5, 7)
    if break_ratio is None:
        h, r_break = h_full, r_top
        broken_top = rng.random() < 0.50
    else:
        h = h_full * break_ratio
        r_break = r_base + (r_top - r_base) * break_ratio
        broken_top = True

    # 三环：柱础 → 柱身中段（微凸肚） → 柱顶（收分到 r_break）
    r_mid = (r_base + (r_break - r_base) * 0.55) * rng.uniform(1.02, 1.10)
    rings = [(r_base, 0.0, 0.0),
             (r_mid, h * rng.uniform(0.50, 0.60), 1.0),
             (r_break, h, 2.0)]
    verts, starts = [], []
    for (rr, zc, jit) in rings:
        starts.append(len(verts))
        for i in range(n_sides):
            a = 2.0 * math.pi * i / n_sides
            k = rng.uniform(0.95, 1.05)
            dz = rng.uniform(-0.035, 0.035) * h * jit
            verts.append((math.cos(a) * rr * k, math.sin(a) * rr * k, zc + dz))

    top = starts[-1]
    if broken_top:
        # 断口：断面沿一个方向轻微倾斜 + 再崩掉一角 → 斜劈断柱，不是尖锥也不是锯平
        ang = rng.uniform(0.0, 6.283)
        amp = h * rng.uniform(0.03, 0.075)
        for i in range(n_sides):
            a = 2.0 * math.pi * i / n_sides
            k = math.cos(a - ang)
            x, y, z = verts[top + i]
            verts[top + i] = (x, y, max(h * 0.10, z + amp * k - amp * 0.35))
        ni = top + rng.randrange(n_sides)
        x, y, z = verts[ni]
        verts[ni] = (x * rng.uniform(0.70, 0.88), y * rng.uniform(0.70, 0.88),
                     z - h * rng.uniform(0.04, 0.10))

    top_c = len(verts)
    txs = sum(verts[top + i][0] for i in range(n_sides)) / n_sides
    tys = sum(verts[top + i][1] for i in range(n_sides)) / n_sides
    tzs = sum(verts[top + i][2] for i in range(n_sides)) / n_sides
    verts.append((txs, tys, tzs - h * rng.uniform(0.0, 0.05)))
    bot_c = len(verts)
    verts.append((0.0, 0.0, 0.0))

    faces = []
    for k in range(len(rings) - 1):
        b0, b1 = starts[k], starts[k + 1]
        for i in range(n_sides):
            j = (i + 1) % n_sides
            faces.append((b0 + i, b0 + j, b1 + j, b1 + i))
    for i in range(n_sides):
        j = (i + 1) % n_sides
        faces.append((top + i, top + j, top_c))
    for i in range(n_sides):
        j = (i + 1) % n_sides
        faces.append((bot_c, j, i))
    return verts, faces, r_base, r_top, n_sides


def _obelisk_geo(rng, h, base_w, break_ratio=None):
    """方尖碑：四面锥台（强收分）+ 柱身微凸 + 顶部按概率断口/钝尖/金尖。

    break_ratio=None：50% 顶部断口（斜断面），35% 崩掉尖的钝头，15% 完整金尖；
    否则按比例截断（无尖，断面倾斜）。
    返回 (verts, faces, top_w)，原点=底面中心。
    """
    top_w = base_w * rng.uniform(0.26, 0.40)
    if break_ratio is None:
        rb = rng.random()
        apex_mode = "break" if rb < 0.50 else ("blunt" if rb < 0.85 else "tip")
    else:
        apex_mode = "cut"

    if apex_mode == "tip":
        apex_h = h * rng.uniform(0.06, 0.10)
        h_body = h - apex_h
    elif apex_mode == "blunt":
        apex_h = h * rng.uniform(0.03, 0.06)
        h_body = h - apex_h
    elif apex_mode == "cut":
        h_body = h * break_ratio
    else:
        h_body = h * rng.uniform(0.86, 0.95)
    wb = base_w + (top_w - base_w) * (h_body / h)

    def ring(w_, z, jx=0.0, jz=0.0, ch=0.14):
        """倒角方柱截面（8 点）：四角削去 ch 比例，避免"矩形柱"读法。"""
        w2 = w_ * 0.5
        c = max(0.0, min(0.35, ch)) * w2
        pts = [(-w2, -(w2 - c)), (-(w2 - c), -w2), (w2 - c, -w2), (w2, -(w2 - c)),
               (w2, w2 - c), (w2 - c, w2), (-(w2 - c), w2), (-w2, w2 - c)]
        out = []
        for (px, py) in pts:
            out.append((px * (1.0 + rng.uniform(-jx, jx)),
                        py * (1.0 + rng.uniform(-jx, jx)),
                        z + rng.uniform(-jz, jz)))
        return out

    mid_z = h_body * rng.uniform(0.50, 0.60)
    mid_w = base_w + (wb - base_w) * (mid_z / max(1e-6, h_body))
    verts = ring(base_w, 0.0)
    verts += ring(mid_w * rng.uniform(1.01, 1.05), mid_z, jx=0.012, jz=0.004 * h)
    verts += ring(wb, h_body, jx=0.035, jz=0.02 * h)

    n_ring = 8
    faces = []
    for base_i in (0, n_ring):
        for i in range(n_ring):
            j = (i + 1) % n_ring
            faces.append((base_i + i, base_i + j, base_i + n_ring + j,
                          base_i + n_ring + i))
    top0 = 2 * n_ring
    faces.append(tuple(range(top0, top0 + n_ring)))    # 顶面（断口台面/尖的底）
    if apex_mode in ("tip", "blunt"):
        apex_idx = len(verts)
        off = 0.0 if apex_mode == "tip" else 0.28 * top_w
        verts.append((rng.uniform(-off, off), rng.uniform(-off, off), h))
        for i in range(n_ring):
            j = (i + 1) % n_ring
            faces.append((top0 + i, top0 + j, apex_idx))
    elif apex_mode == "break":
        # 断口：再削掉一个角，让顶面读成"被砸断的截面"
        verts[top0 + rng.randrange(n_ring)] = (
            verts[top0][0], verts[top0][1],
            verts[top0][2] - h * rng.uniform(0.02, 0.05))
    faces.append(tuple(reversed(range(n_ring))))
    return verts, faces, top_w


def _rune_band(rng, mesh, mats, center, normal, band_w, band_h,
               n_cols, n_rows, glow, up_hint=None):
    """在过 center、法线为 normal 的平面上刻一片异文符文带。

    字形 = 小盒体阵列（竖笔/横笔/方点 + 随机缺字），像失传文字的残篇。
    带级发光：glow=True 整带用 RK_RuneGlow（幽蓝青发光），否则 RK_RuneDead
    （哑光黑曜刻痕，风化失效）——同群内或明或灭，只有部分符文发亮。
    up_hint：带纵向的期望方向（竖直面传世界系 up，随构件倾斜）。
    """
    n = Vector(normal).normalized()
    if up_hint is not None:
        vv = Vector(up_hint).normalized()
        vv = vv - n * vv.dot(n)
        if vv.length < 1e-4:
            vv = n.cross(Vector((0.0, 0.0, 1.0)))
    else:
        vv = n.cross(Vector((0.0, 0.0, 1.0)))
        if vv.length < 1e-4:  # 竖直法线（水平面）：纵向取 -Y
            vv = Vector((0.0, -1.0, 0.0))
    vv = vv - n * vv.dot(n)
    vv.normalize()
    hh = n.cross(vv).normalized()  # 保证 (hh, n, vv) 右手系，避免镜像翻法线
    m = Matrix(((hh.x, n.x, vv.x), (hh.y, n.y, vv.y), (hh.z, n.z, vv.z)))
    mat = mats["rune_glow"] if glow else mats["rune_dead"]
    lift = 0.006                   # 贴合面少许浮出，避免与石面 z-fighting
    cw, chh = band_w / n_cols, band_h / n_rows
    center = Vector(center)
    for i in range(n_cols):
        for j in range(n_rows):
            if rng.random() < 0.20:
                continue           # 缺字间隙
            kind = rng.random()
            if kind < 0.30:        # 横笔
                gw, gh = cw * rng.uniform(0.50, 0.80), chh * rng.uniform(0.15, 0.26)
            elif kind < 0.62:      # 竖笔
                gw, gh = cw * rng.uniform(0.15, 0.26), chh * rng.uniform(0.45, 0.80)
            else:                  # 方点
                gw, gh = cw * rng.uniform(0.28, 0.50), chh * rng.uniform(0.28, 0.50)
            gx = (i + 0.5) * cw - band_w * 0.5 + rng.uniform(-0.12, 0.12) * cw
            gy = (j + 0.5) * chh - band_h * 0.5 + rng.uniform(-0.12, 0.12) * chh
            # 平贴合刻痕：2 tri/笔画（旧版 12 tri 盒体让符文几何反压过石材本体）
            base = center + hh * gx + vv * gy + n * lift
            hgw, hgh = gw * 0.5, gh * 0.5
            q = ((-hgw, 0.0, -hgh), (-hgw, 0.0, hgh),
                 (hgw, 0.0, hgh), (hgw, 0.0, -hgh))
            mesh.add(mat, [tuple(m @ Vector(co) + base) for co in q],
                     [(0, 1, 2, 3)])


def _rune_on_column(rng, mesh, mats, xf, r_base, r_top, h_broken, h_full,
                    n_sides, loc, glow_ratio, size, glow=None, front=False):
    """柱身符文带：选一个侧面，锚点随构件旋转摆到位，带级发光。

    glow=None 时按 glow_ratio 随机决定；front=True 时选朝 +X 的观察面。
    """
    if front:
        fi = 0                 # 朝 +X 的观察面（预览与正视最易见）
    else:
        fi = rng.randrange(n_sides)
    am = 2.0 * math.pi * (fi + 0.5) / n_sides
    zb = h_broken * rng.uniform(0.40, 0.72)
    r_h = r_base + (r_top - r_base) * (zb / h_full)
    face_w = 2.0 * r_h * math.sin(math.pi / n_sides)
    nl = Vector((math.cos(am), math.sin(am), 0.0))
    cl = nl * (r_h + 0.002) + Vector((0.0, 0.0, zb))
    _rune_band(rng, mesh, mats, Vector(loc) + Vector(xf(cl)), Vector(xf(nl)),
               face_w * 0.80, min(h_broken * 0.46, size * 0.62),
               3, 5, glow=rng.random() < glow_ratio if glow is None else glow,
               up_hint=xf(Vector((0.0, 0.0, 1.0))))


# ================================================================ 石柱群

def make_pillar(rng, mats, mesh, params):
    """石柱群：裂台基座 + 3~5 根立柱（高矮参差、个别断损），柱身符文明灭。"""
    size = params["size"]
    pw = size * rng.uniform(2.4, 2.9)
    pd = size * rng.uniform(1.6, 1.9)
    h1 = size * rng.uniform(0.24, 0.32)
    h2 = size * rng.uniform(0.14, 0.19)

    # 两层台基，上层上缘参差
    verts, faces = _box_geo(pw, pd, h1)
    mesh.add(mats["rock"], verts, faces, loc=(0, 0, h1 / 2))
    pw2, pd2 = pw * rng.uniform(0.82, 0.90), pd * rng.uniform(0.78, 0.88)
    verts, faces = _box_geo(pw2, pd2, h2)
    for idx in (4, 5, 6, 7):
        verts[idx] = (verts[idx][0] + rng.uniform(-0.05, 0.05) * size,
                      verts[idx][1] + rng.uniform(-0.05, 0.05) * size,
                      verts[idx][2] + rng.uniform(-0.03, 0.01) * size)
    mesh.add(mats["rock"], verts, faces, loc=(0, 0, h1 + h2 / 2))

    # 台基侧面横排符文（主符文常亮，柱身明灭随机）
    _rune_band(rng, mesh, mats, (pw / 2, 0, h1 * 0.55), (1, 0, 0),
               pd * 0.72, h1 * 0.62, 6, 1, glow=True,
               up_hint=(0, 0, 1))

    # 立柱两排参差摆位（柱距 > 柱径，避免黏成一坨）
    n = rng.randint(3, 5)
    glow_ratio = rng.uniform(0.30, 0.55)
    top_z = h1 + h2
    rows = 1 if n <= 3 else 2
    half = (n + 1) // 2
    spacing = min(size * rng.uniform(0.62, 0.80), pw2 * 0.30)
    for k in range(n):
        row = 0 if rows == 1 else (0 if k < half else 1)
        cnt = n if rows == 1 else (half if row == 0 else n - half)
        kk = k if rows == 1 else (k if row == 0 else k - half)
        x = (kk - (cnt - 1) * 0.5) * spacing + rng.uniform(-0.05, 0.05) * size
        y = (pd2 * 0.22 if row == 0 else -pd2 * 0.24) + rng.uniform(-0.04, 0.04) * size
        broken = rng.random() < 0.28
        h = size * rng.uniform(1.35, 2.05)
        br = rng.uniform(0.45, 0.75) if broken else None
        verts, faces, r_base, r_top, n_sides = _column_geo(rng, size, h, br)
        tilt = rng.uniform(0.05, 0.16) if broken else rng.uniform(0.005, 0.04)
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=tilt)
        z0 = top_z - size * rng.uniform(0.02, 0.05)  # 微嵌入台面
        _place_piece(mesh, mats["rock"], verts, faces, xf, loc=(x, y, z0))
        _rune_on_column(rng, mesh, mats, xf, r_base, r_top,
                        h * (br if br is not None else 1.0), h,
                        n_sides, (x, y, z0), glow_ratio, size)


# ================================================================ 拱门群

def make_arch(rng, mats, mesh, params):
    """拱门群：台基上的完整石拱 + 两侧断柱与散落块石，符文明灭。"""
    size = params["size"]
    col_w = size * rng.uniform(0.20, 0.26)
    col_d = col_w * rng.uniform(0.95, 1.15)
    col_h = size * rng.uniform(0.90, 1.20)
    span = size * rng.uniform(0.80, 1.05)      # 净跨（两柱内面间距）
    plat_h = size * rng.uniform(0.16, 0.22)
    plat_w = span + col_w * 2.6
    plat_d = col_d * 3.0

    # 台基 + 侧面符文（主符文常亮）
    verts, faces = _box_geo(plat_w, plat_d, plat_h)
    mesh.add(mats["rock"], verts, faces, loc=(0, 0, plat_h / 2))
    _rune_band(rng, mesh, mats, (plat_w / 2, 0, plat_h * 0.55), (1, 0, 0),
               plat_d * 0.72, plat_h * 0.62, 6, 1, glow=True,
               up_hint=(0, 0, 1))

    # 两根拱立柱（立于台面）：带收分的墩柱 + 柱顶檐板（impost）
    col_outer = []
    for sx in (-1, 1):
        cx = sx * (span * 0.5 + col_w * 0.5)
        verts, faces = _prism_geo(rng, col_w, col_d, col_h,
                                  n_sides=rng.choice((4, 5, 5)),
                                  bot_scale=rng.uniform(1.10, 1.20),
                                  top_scale=rng.uniform(0.90, 0.98),
                                  rough=0.10, cap_jitter=0.10)
        jitter = 0.02 * size
        verts = [(co[0] + rng.uniform(-jitter, jitter),
                  co[1] + rng.uniform(-jitter, jitter),
                  co[2] + rng.uniform(-jitter * 0.3, jitter * 0.3))
                 for co in verts]
        mesh.add(mats["rock"], verts, faces, loc=(cx, 0, plat_h + col_h * 0.5))
        # 柱顶檐板：比柱身宽出一圈，拱脚因此有承托体积，不再是从细棍上长出来的纸带
        cap_w = col_w * rng.uniform(1.18, 1.32)
        cverts, cfaces = _prism_geo(rng, cap_w, col_d * 1.08, size * 0.05,
                                    n_sides=4, bot_scale=1.0,
                                    top_scale=rng.uniform(0.88, 0.96),
                                    rough=0.05, cap_jitter=0.06)
        mesh.add(mats["rock"], cverts, cfaces,
                 loc=(cx, 0, plat_h + col_h - size * 0.024))
        col_outer.append((cx, sx, cap_w * 0.5))

    # 拱顶：半圆券，拱石逐块内收/外凸 + 拱心石加厚（不再是一根光滑弯管）
    n_seg = rng.randint(10, 14)
    r_in = span * 0.5
    r_out = span * 0.5 + col_w * 1.10
    depth = col_d * rng.uniform(1.02, 1.14)
    z0 = plat_h + col_h
    mid = n_seg // 2

    ri, ro, de, dz = [], [], [], []
    for k in range(n_seg + 1):
        jr = 1.0 + rng.uniform(-0.035, 0.035)
        kx, kr = (0.15, -0.11) if k == mid else (0.0, 0.0)
        ri.append(r_in * (jr + kr))
        ro.append(r_out * (1.0 + rng.uniform(-0.03, 0.03) + kx))
        de.append(depth * rng.uniform(0.94, 1.06))
        dz.append(rng.uniform(-0.012, 0.012) * size)

    verts = []
    faces = []
    for i in range(n_seg + 1):
        a = math.pi * i / n_seg
        ca, sa = math.cos(a), math.sin(a)
        hd = de[i] / 2
        zi = z0 + sa * ri[i] + dz[i]
        zo = z0 + sa * ro[i] + dz[i]
        verts.append((ca * ri[i], -hd, zi))
        verts.append((ca * ri[i], hd, zi))
        verts.append((ca * ro[i], -hd, zo))
        verts.append((ca * ro[i], hd, zo))

    for i in range(n_seg):
        b = i * 4
        nb = (i + 1) * 4
        faces.append((b, b + 1, nb + 1, nb))
        faces.append((b + 2, nb + 2, nb + 3, b + 3))
        faces.append((b, nb, nb + 2, b + 2))
        faces.append((b + 1, b + 3, nb + 3, nb + 1))
    faces.append((0, 2, 3, 1))
    last = n_seg * 4
    faces.append((last, last + 1, last + 3, last + 2))

    mesh.add(mats["rock"], verts, faces)

    # 拱肩石：贴在券外侧、咬进券体的碎块（悬空摆会读成漂浮的方块）
    for k in (2, n_seg - 2):
        a = math.pi * k / n_seg
        ca, sa = math.cos(a), math.sin(a)
        bw = (ro[k] - ri[k]) * rng.uniform(0.85, 1.10)
        bd = de[k] * rng.uniform(0.70, 0.95)
        bh = size * rng.uniform(0.11, 0.17)
        rr = ro[k] - bw * 0.22
        verts2, faces2 = _prism_geo(rng, bw, bd, bh, n_sides=4,
                                    bot_scale=1.0,
                                    top_scale=rng.uniform(0.82, 0.94),
                                    rough=0.12, cap_jitter=0.20)
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283),
                          tilt=rng.uniform(0.0, 0.18))
        _place_piece(mesh, mats["rock"], verts2, faces2, xf,
                     loc=(ca * rr, 0.0, z0 + sa * rr - bh * 0.25))

    # 立柱外侧面符文（朝 +X 观察面，或明或灭）
    glow_ratio = rng.uniform(0.3, 0.55)
    cx, sx, chw = col_outer[1]
    _rune_band(rng, mesh, mats,
               (cx + sx * (chw + 0.004), 0, plat_h + col_h * 0.5),
               (sx, 0, 0), col_d * 0.72, col_h * 0.42, 3, 3,
               glow=rng.random() < glow_ratio, up_hint=(0, 0, 1))

    # 两侧断柱（60% 概率出现）
    for sx in (-1, 1):
        if rng.random() < 0.4:
            continue
        bx = sx * (span * 0.5 + col_w * 2.1)
        by = rng.uniform(-0.2, 0.2) * size
        h = size * rng.uniform(0.75, 1.15)
        verts, faces, r_base, r_top, n_sides = _column_geo(
            rng, size, h, rng.uniform(0.55, 0.85))
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283),
                          tilt=rng.uniform(0.03, 0.12))
        zc = plat_h - size * 0.03
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(bx, by, zc))
        _rune_on_column(rng, mesh, mats, xf, r_base, r_top, h * 0.65, h,
                        n_sides, (bx, by, zc), glow_ratio, size)

    # 前沿倒伏块石 1~2
    for _ in range(rng.randint(1, 2)):
        s = size * rng.uniform(0.16, 0.30)
        verts, faces = _box_geo(s * rng.uniform(0.9, 1.4), s,
                                s * rng.uniform(0.35, 0.6))
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0, 0.35))
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(rng.uniform(-plat_w, plat_w) * 0.35,
                          plat_d * 0.5 + s * rng.uniform(0.6, 1.2), s * 0.2),
                     sink=s * 0.2)


# ================================================================ 方尖碑群

def make_obelisk(rng, mats, mesh, params):
    """方尖碑群：双层台基 + 主碑与两座小碑（或倾斜残碑），碑面符文明灭。"""
    size = params["size"]
    pw = size * rng.uniform(2.0, 2.4)
    pd = size * rng.uniform(1.5, 1.8)
    h1 = size * rng.uniform(0.24, 0.32)
    h2 = size * rng.uniform(0.14, 0.18)
    verts, faces = _box_geo(pw, pd, h1)
    mesh.add(mats["rock"], verts, faces, loc=(0, 0, h1 / 2))
    pw2, pd2 = pw * 0.8, pd * 0.78
    verts, faces = _box_geo(pw2, pd2, h2)
    mesh.add(mats["rock"], verts, faces, loc=(0, 0, h1 + h2 / 2))
    _rune_band(rng, mesh, mats, (pw / 2, 0, h1 * 0.55), (1, 0, 0),
               pd * 0.72, h1 * 0.62, 6, 1, glow=True,
               up_hint=(0, 0, 1))
    top_z = h1 + h2
    glow_ratio = rng.uniform(0.3, 0.55)

    def add_obelisk(h, base_w, x, y, tilt, broken=False, force_rune=False):
        br = rng.uniform(0.4, 0.6) if broken else None
        verts, faces, top_w = _obelisk_geo(rng, h, base_w, br)
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=tilt)
        z0 = top_z - size * 0.03
        _place_piece(mesh, mats["rock"], verts, faces, xf, loc=(x, y, z0))
        if not broken and (force_rune or rng.random() < 0.55):
            # 只留正面一带符文（主碑常亮），取消侧带：符文几何不再压过石材
            nx, ny = 1, 0
            zf = h * 0.45
            r_f = (base_w + (top_w - base_w) * (zf / h)) * 0.5
            _rune_band(rng, mesh, mats,
                       Vector((x, y, z0)) + Vector(xf(Vector((nx * r_f, ny * r_f, zf)))),
                       Vector(xf(Vector((nx, ny, 0.0)))),
                       base_w * 0.6, h * 0.26, 3, 4, True,
                       up_hint=xf(Vector((0, 0, 1))))

    # 主碑
    add_obelisk(size * rng.uniform(1.9, 2.4), size * rng.uniform(0.30, 0.40),
                rng.uniform(-0.1, 0.1) * size, rng.uniform(-0.08, 0.08) * size,
                rng.uniform(-0.04, 0.04), force_rune=True)
    # 小碑两座（可能倾斜残碑）
    for sx in (-1, 1):
        if rng.random() < 0.25:
            continue
        broken = rng.random() < 0.4
        h = size * (rng.uniform(0.55, 0.85) if broken else rng.uniform(0.8, 1.15))
        add_obelisk(h, size * rng.uniform(0.18, 0.26),
                    sx * pw2 * rng.uniform(0.28, 0.38),
                    -pd2 * rng.uniform(0.22, 0.34),
                    rng.uniform(0.06, 0.22), broken)

    # 倒伏碑段（截断锥台躺地）+ 散块
    for _ in range(rng.randint(1, 2)):
        h = size * rng.uniform(0.35, 0.55)
        verts, faces, _tw = _obelisk_geo(rng, h, size * rng.uniform(0.2, 0.3),
                                         rng.uniform(0.4, 0.7))
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283),
                          tilt=math.pi / 2 * rng.uniform(0.88, 1.0))
        ang = rng.uniform(0, 6.283)
        d = size * rng.uniform(0.7, 1.1)
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(math.cos(ang) * d, math.sin(ang) * d, h * 0.3),
                     sink=h * 0.15)
    s = size * rng.uniform(0.14, 0.22)
    verts, faces = _box_geo(s * 1.3, s, s * 0.7)
    xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0, 0.4))
    _place_piece(mesh, mats["rock"], verts, faces, xf,
                 loc=(rng.uniform(-1, 1) * pw2 * 0.4, pd2 * 0.45, s * 0.3),
                 sink=s * 0.2)


# ================================================================ 矿脉岩

def make_ore_rock(rng, mats, mesh, params, verts, faces, spec):
    """矿脉岩：boulder 基底 + 连续脉络状发光矿脉（相邻面扩散，非随机离散）。

    晶簇岩是凸出的八面体晶体；矿脉岩是嵌入岩石表面的发光脉络。
    """
    ratio = spec["ratio"]
    n_target = max(3, int(len(faces) * ratio))

    # 构建面邻接关系
    adj = {i: set() for i in range(len(faces))}
    for i, f in enumerate(faces):
        for j, g in enumerate(faces):
            if i != j and len(set(f) & set(g)) >= 2:  # 共享至少2个顶点
                adj[i].add(j)
                adj[j].add(i)

    # 从种子面开始，BFS 扩散形成连续脉络
    ore_set = set()
    seed_face = rng.randint(0, len(faces) - 1)
    queue = [seed_face]
    ore_set.add(seed_face)

    while queue and len(ore_set) < n_target:
        cur = queue.pop(0)
        neighbors = [n for n in adj[cur] if n not in ore_set]
        if neighbors:
            # 优先选择与当前面法线方向相近的邻居（脉络更流畅）
            next_face = rng.choice(neighbors)
            ore_set.add(next_face)
            queue.append(next_face)
        # 随机分叉，增加脉络分支感
        if rng.random() < 0.35 and len(ore_set) < n_target:
            branch = rng.choice(list(adj.keys()))
            if branch not in ore_set:
                ore_set.add(branch)
                queue.append(branch)

    rock_faces = [faces[i] for i in range(len(faces)) if i not in ore_set]
    ore_faces = [faces[i] for i in ore_set]
    size = params["size"]
    if rock_faces:
        mesh.add(mats["rock"], verts, rock_faces, scale=(size, size, size))
    if ore_faces:
        mesh.add(mats["ore"], verts, ore_faces, scale=(size, size, size))


# ================================================================ 残破遗迹

def make_broken_pillar(rng, mats, mesh, params, sink_ratio):
    """断柱群：残台基 + 弧列/散布的断柱 + 倒伏柱段 + 碎块，符文或明或灭。"""
    size = params["size"]
    glow_ratio = rng.uniform(0.30, 0.50)
    layout = rng.choice(("arc", "scatter"))
    n = rng.randint(3, 5)

    # 残台基残迹 1~2 块（低矮、边缘参差、错位叠放）
    for _ in range(rng.randint(1, 2)):
        rw = size * rng.uniform(1.3, 1.9)
        rd = size * rng.uniform(0.9, 1.3)
        rh = size * rng.uniform(0.12, 0.20)
        verts, faces = _box_geo(rw, rd, rh)
        for idx in (4, 5, 6, 7):
            verts[idx] = (verts[idx][0] + rng.uniform(-0.06, 0.02) * size,
                          verts[idx][1] + rng.uniform(-0.06, 0.02) * size,
                          verts[idx][2] + rng.uniform(-0.03, 0.005) * size)
        xf0 = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0, 0.05))
        bx = rng.uniform(-0.35, 0.35) * size
        by = rng.uniform(-0.3, 0.3) * size
        _place_piece(mesh, mats["rock"], verts, faces, xf0,
                     loc=(bx, by, rh / 2), sink=size * sink_ratio * 0.55)

    for k in range(n):
        if layout == "arc" and n > 1:
            ang = math.pi * (0.2 + 0.6 * k / (n - 1)) + rng.uniform(-0.12, 0.12)
            d = size * rng.uniform(0.9, 1.2)
        else:
            ang = rng.uniform(0, 6.283)
            d = size * rng.uniform(0.35, 1.2)
        x, y = math.cos(ang) * d, math.sin(ang) * d
        h = size * rng.uniform(1.3, 2.1)
        br = rng.uniform(0.30, 0.70)
        verts, faces, r_base, r_top, n_sides = _column_geo(rng, size, h, br)
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0.05, 0.24))
        sink = size * sink_ratio * rng.uniform(0.5, 1.2)
        _place_piece(mesh, mats["rock"], verts, faces, xf, loc=(x, y, 0), sink=sink)
        # 第一根柱符文常亮且朝前（主符文），其余明灭随机
        glow = True if k == 0 else rng.random() < glow_ratio
        _rune_on_column(rng, mesh, mats, xf, r_base, r_top, h * br, h,
                        n_sides, (x, y, -sink), glow_ratio, size,
                        glow=glow, front=(k == 0))

    # 倒伏柱段 1~2
    for _ in range(rng.randint(1, 2)):
        h = size * rng.uniform(0.6, 1.0)
        verts, faces, r_base, _rt, _ns = _column_geo(rng, size, h,
                                                     rng.uniform(0.5, 0.9))
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283),
                          tilt=math.pi / 2 * rng.uniform(0.88, 1.0))
        ang, d = rng.uniform(0, 6.283), size * rng.uniform(0.7, 1.1)
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(math.cos(ang) * d, math.sin(ang) * d, r_base * 0.9),
                     sink=r_base * rng.uniform(0.3, 0.6))

    # 碎块 3~5（扁板状，避免正方体突兀感）
    for _ in range(rng.randint(3, 5)):
        s = size * rng.uniform(0.12, 0.24)
        verts, faces = _box_geo(s * rng.uniform(0.9, 1.4), s * rng.uniform(0.8, 1.2),
                                s * rng.uniform(0.35, 0.65))
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0, 0.5))
        ang, d = rng.uniform(0, 6.283), size * rng.uniform(0.3, 1.2)
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(math.cos(ang) * d, math.sin(ang) * d, s * 0.2),
                     sink=size * sink_ratio * rng.uniform(0.3, 0.8))


def make_broken_arch(rng, mats, mesh, params, sink_ratio):
    """塌拱群：半塌拱门 + 散落拱石 + 侧旁断柱，残柱符文或明或灭。"""
    size = params["size"]
    col_w = size * rng.uniform(0.20, 0.26)
    col_d = col_w * rng.uniform(0.95, 1.15)
    col_h = size * rng.uniform(0.85, 1.15)
    span = size * rng.uniform(0.80, 1.05)      # 净跨（两柱内面间距）

    all_verts = []
    all_faces = []

    # 左柱保留，右柱可能断裂（50% 概率右柱也断一截）
    rp_h = col_h
    for sx in (-1, 1):
        cx = sx * (span * 0.5 + col_w * 0.5)
        ch = col_h
        if sx == 1 and rng.random() < 0.5:
            ch = col_h * rng.uniform(0.4, 0.7)  # 右柱断裂
            rp_h = ch
        verts, faces = _slab_geo(col_w, col_d, ch)
        jitter = 0.03 * size
        verts = [(co[0] + rng.uniform(-jitter, jitter),
                  co[1] + rng.uniform(-jitter, jitter),
                  co[2] + rng.uniform(-jitter * 0.3, jitter * 0.3))
                 for co in verts]
        off = len(all_verts)
        all_verts.extend([(co[0] + cx, co[1], co[2] + ch * 0.5) for co in verts])
        all_faces.extend([tuple(i + off for i in f) for f in faces])

    # 拱顶：连续坍塌段（从右端断起，留左端连续残拱，避免浮空孤段）
    n_seg = rng.randint(10, 14)
    r_in = span * 0.5
    r_out = span * 0.5 + col_w
    depth = col_d
    z0 = col_h                    # 拱脚落在左柱柱顶
    n_drop = int(round(n_seg * rng.uniform(0.15, 0.35)))

    arch_verts = []
    for i in range(n_seg + 1):
        a = math.pi * i / n_seg
        ca, sa = math.cos(a), math.sin(a)
        arch_verts.append((ca * r_in, -depth / 2, z0 + sa * r_in))
        arch_verts.append((ca * r_in, depth / 2, z0 + sa * r_in))
        arch_verts.append((ca * r_out, -depth / 2, z0 + sa * r_out))
        arch_verts.append((ca * r_out, depth / 2, z0 + sa * r_out))

    arch_faces = []
    for i in range(n_seg):
        if i < n_drop:
            continue  # 右端连续坍塌缺失
        b = i * 4
        nb = (i + 1) * 4
        arch_faces.append((b, b + 1, nb + 1, nb))
        arch_faces.append((b + 2, nb + 2, nb + 3, b + 3))
        arch_faces.append((b, nb, nb + 2, b + 2))
        arch_faces.append((b + 1, b + 3, nb + 3, nb + 1))

    off = len(all_verts)
    all_verts.extend(arch_verts)
    all_faces.extend([tuple(i + off for i in f) for f in arch_faces])
    if 0 < n_drop:  # 断口端盖，封住空心管（法线朝坍塌侧）
        b = n_drop * 4
        all_faces.append(tuple(i + off for i in (b + 1, b + 3, b + 2, b)))

    # 整体倾斜下沉（变换保留给符文锚点共用）
    xf = _piece_xform(rng, tilt=rng.uniform(0.05, 0.18))
    sink = size * sink_ratio * 0.8
    mesh.add(mats["rock"], [xf(v) for v in all_verts], all_faces, loc=(0, 0, -sink))

    # 右柱外侧面符文（朝 +X 观察面，主符文常亮）
    glow_ratio = rng.uniform(0.25, 0.5)
    cl = Vector((span * 0.5 + col_w + 0.004, 0.0, rp_h * 0.55))
    _rune_band(rng, mesh, mats,
               Vector(xf(cl)) + Vector((0, 0, -sink)), xf(Vector((1, 0, 0))),
               col_d * 0.72, rp_h * 0.55, 3, 3, glow=True,
               up_hint=xf(Vector((0, 0, 1))))

    # 散落拱石（坍塌段掉落）2~4，避开正前扇区
    for _ in range(rng.randint(2, 4)):
        s = size * rng.uniform(0.10, 0.20)
        verts, faces = _box_geo(s * rng.uniform(0.9, 1.5), s,
                                s * rng.uniform(0.5, 0.8))
        xf2 = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0, 0.5))
        ang, d = rng.uniform(0, 6.283), size * rng.uniform(0.5, 1.2)
        dx, dy = math.cos(ang) * d, math.sin(ang) * d
        if dy > 0:
            dy = -dy
        _place_piece(mesh, mats["rock"], verts, faces, xf2,
                     loc=(dx, dy, s * 0.3),
                     sink=size * sink_ratio * rng.uniform(0.4, 0.9))

    # 侧旁断柱
    if rng.random() < 0.7:
        bx = (span * 0.5 + col_w * 2.2) * rng.choice((-1, 1))
        h = size * rng.uniform(0.5, 0.85)
        verts, faces, r_base, r_top, n_sides = _column_geo(rng, size, h,
                                                           rng.uniform(0.4, 0.7))
        xf3 = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0.06, 0.22))
        sink3 = size * sink_ratio * rng.uniform(0.4, 0.8)
        _place_piece(mesh, mats["rock"], verts, faces, xf3,
                     loc=(bx, rng.uniform(-0.3, 0.3) * size, 0), sink=sink3)
        _rune_on_column(rng, mesh, mats, xf3, r_base, r_top, h * 0.55, h,
                        n_sides, (bx, 0, -sink3), glow_ratio, size)


def make_broken_obelisk(rng, mats, mesh, params, sink_ratio):
    """残碑群：折断倾斜的主碑 + 散落的碑段 + 小残碑，碑面符文或明或灭。"""
    size = params["size"]
    h = size * rng.uniform(2.0, 2.6)
    base_w = size * rng.uniform(0.30, 0.40)
    break_ratio = rng.uniform(0.45, 0.65)

    glow_ratio = rng.uniform(0.25, 0.5)
    xf = _piece_xform(rng, tilt=rng.uniform(0.10, 0.35))
    sink = size * sink_ratio * 0.8
    verts, faces, top_w = _obelisk_geo(rng, h, base_w, break_ratio)
    _place_piece(mesh, mats["rock"], verts, faces, xf, loc=(0, 0, 0), sink=sink)

    # 碑面符文（折断面以下，正面常亮、侧面明灭随机）
    hb = h * break_ratio
    zf = hb * 0.5
    r_f = (base_w + (top_w - base_w) * break_ratio) * 0.5
    for bi, (nx, ny) in enumerate(((1, 0), (0, 1))):
        _rune_band(rng, mesh, mats,
                   Vector(xf(Vector((nx * r_f, ny * r_f, zf)))) + Vector((0, 0, -sink)),
                   xf(Vector((nx, ny, 0.0))),
                   base_w * 0.55, hb * 0.55, 3, 4,
                   glow=True if bi == 0 else rng.random() < glow_ratio,
                   up_hint=xf(Vector((0, 0, 1))))

    # 倒伏碑段（截断锥台躺地，指向随机）
    th = size * rng.uniform(0.35, 0.50)
    verts, faces, _tw = _obelisk_geo(rng, th, base_w * rng.uniform(0.55, 0.70),
                                     rng.uniform(0.5, 0.75))
    xf2 = _piece_xform(rng, yaw=rng.uniform(0, 6.283),
                       tilt=math.pi / 2 * rng.uniform(0.88, 1.0))
    ang = rng.uniform(0, 6.283)
    d = size * rng.uniform(0.6, 1.0)
    _place_piece(mesh, mats["rock"], verts, faces, xf2,
                 loc=(math.cos(ang) * d, math.sin(ang) * d, th * 0.3),
                 sink=th * rng.uniform(0.1, 0.25))

    # 小残碑一座
    if rng.random() < 0.7:
        sh = size * rng.uniform(0.5, 0.8)
        verts, faces, _tw = _obelisk_geo(rng, sh, size * rng.uniform(0.16, 0.22),
                                         rng.uniform(0.4, 0.6))
        xf3 = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0.1, 0.3))
        ang, d = rng.uniform(0, 6.283), size * rng.uniform(0.8, 1.2)
        _place_piece(mesh, mats["rock"], verts, faces, xf3,
                     loc=(math.cos(ang) * d, math.sin(ang) * d, 0),
                     sink=size * sink_ratio * rng.uniform(0.4, 0.8))

    # 散块 2~4
    for _ in range(rng.randint(2, 4)):
        s = size * rng.uniform(0.08, 0.18)
        verts, faces = _box_geo(s * 1.2, s, s * 0.6)
        xf4 = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0, 0.5))
        ang, d = rng.uniform(0, 6.283), size * rng.uniform(0.3, 1.1)
        _place_piece(mesh, mats["rock"], verts, faces, xf4,
                     loc=(math.cos(ang) * d, math.sin(ang) * d, s * 0.35),
                     sink=size * sink_ratio * rng.uniform(0.3, 0.8))


def make_ruin_base(rng, mats, mesh, params, sink_ratio):
    """残基群：多层台基（矩形/L形/圆形三种布局）+ 柱础残段 + 倾靠残板。"""
    size = params["size"]
    glow_ratio = rng.uniform(0.3, 0.55)
    sink = size * sink_ratio
    z0 = -sink
    kind = rng.choice(("wide", "L", "round"))

    def plat(w, d, h, x=0.0, y=0.0):
        verts, faces = _box_geo(w, d, h)
        for idx in (4, 5, 6, 7):
            verts[idx] = (verts[idx][0] + rng.uniform(-0.04, 0.04) * size,
                          verts[idx][1] + rng.uniform(-0.04, 0.04) * size,
                          verts[idx][2] + rng.uniform(-0.02, 0.005) * size)
        mesh.add(mats["rock"], verts, faces, loc=(x, y, z0 + h / 2))

    if kind == "wide":
        fw, fd = size * rng.uniform(2.0, 2.5), size * rng.uniform(1.5, 1.9)
        fh = size * rng.uniform(0.30, 0.40)
        plat(fw, fd, fh)
        plat(fw * rng.uniform(0.6, 0.75), fd * rng.uniform(0.6, 0.75), fh * 0.55,
             rng.uniform(-0.1, 0.1) * size, rng.uniform(-0.1, 0.1) * size)
        band_pos = (fw / 2, 0, z0 + fh * 0.55)     # 朝 +X 观察面
        band_norm = (1, 0, 0)
        band_w = fd * 0.72
        band_h = fh * 0.62
    elif kind == "L":
        w1, d1 = size * rng.uniform(1.8, 2.2), size * rng.uniform(1.2, 1.5)
        fh = size * rng.uniform(0.30, 0.40)
        plat(w1, d1, fh)
        w2, d2, h2 = w1 * rng.uniform(0.4, 0.55), d1 * rng.uniform(0.7, 0.9), fh * 0.75
        wcx = w1 / 2 + w2 / 2 - w2 * 0.3
        wcy = d1 / 2 + d2 / 2 - d2 * 0.3
        plat(w2, d2, h2, wcx, wcy)
        fw, fd = w1, d1
        band_pos = (wcx + w2 / 2, wcy, z0 + h2 * 0.55)   # 翼部朝 +X 侧面
        band_norm = (1, 0, 0)
        band_w = d2 * 0.72
        band_h = h2 * 0.62
    else:  # round：多边形残基（原造型）+ 符文
        h1 = size * rng.uniform(0.28, 0.40)
        r = size * rng.uniform(0.9, 1.1)
        n_sides = rng.randint(6, 8)
        fi = 0
        verts, faces = [], []
        for i in range(n_sides):
            a = 2.0 * math.pi * i / n_sides
            verts.append((math.cos(a) * r, math.sin(a) * r, 0.0))
        for i in range(n_sides):
            a = 2.0 * math.pi * i / n_sides
            rr = r * rng.uniform(0.8, 1.02)
            verts.append((math.cos(a) * rr, math.sin(a) * rr, h1 * rng.uniform(0.85, 1.0)))
        top_c = len(verts)
        verts.append((0.0, 0.0, h1 * rng.uniform(0.9, 1.0)))
        bot_c = len(verts)
        verts.append((0.0, 0.0, 0.0))
        for i in range(n_sides):
            j = (i + 1) % n_sides
            if rng.random() < 0.2 and i != fi:
                continue  # 边缘破碎（符文面保留）
            faces.append((i, j, n_sides + j, n_sides + i))
        for i in range(n_sides):
            j = (i + 1) % n_sides
            faces.append((n_sides + i, n_sides + j, top_c))
        for i in range(n_sides):
            j = (i + 1) % n_sides
            faces.append((bot_c, j, i))
        xf = _piece_xform(rng, tilt=rng.uniform(0, 0.06))
        mesh.add(mats["rock"], [xf(v) for v in verts], faces, loc=(0, 0, z0 + h1 / 2))
        fw, fd, fh = 2 * r, 2 * r, h1
        am = 2.0 * math.pi * (fi + 0.5) / n_sides  # 朝 +X 观察面
        nl = Vector((math.cos(am), math.sin(am), 0.0))
        _rune_band(rng, mesh, mats,
                   Vector(xf(nl * (r * 0.92) + Vector((0, 0, h1 * 0.5)))) + Vector((0, 0, z0)),
                   xf(nl), r * 0.5, h1 * 0.5, 3, 3,
                   glow=True, up_hint=xf(Vector((0, 0, 1))))

    # 台基侧面横排符文（主符文常亮；round 已带侧带）
    if kind != "round":
        _rune_band(rng, mesh, mats, band_pos, band_norm, band_w, band_h, 6, 1,
                   glow=True, up_hint=(0, 0, 1))

    # 柱础残段 2~3（立于台面）
    for _ in range(rng.randint(2, 3)):
        h = size * rng.uniform(0.55, 0.95)
        verts, faces, r_base, r_top, n_sides = _column_geo(rng, size, h,
                                                           rng.uniform(0.6, 0.9))
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0.03, 0.15))
        x = rng.uniform(-0.3, 0.3) * fw
        y = rng.uniform(-0.22, 0.22) * fd
        zc = z0 + fh - size * 0.02
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(x, y, zc))
        _rune_on_column(rng, mesh, mats, xf, r_base, r_top, h * 0.6, h,
                        n_sides, (x, y, zc), glow_ratio, size)

    # 断裂檐板：横搭在台基顶上、一端悬出（比竖立斜板从低角度更易读）
    sl_w = size * rng.uniform(0.7, 1.0)
    sl_d = size * rng.uniform(0.24, 0.34)
    sl_h = size * rng.uniform(0.10, 0.16)
    verts, faces = _box_geo(sl_w, sl_d, sl_h)
    xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0.06, 0.18))
    ang, d = rng.uniform(0, 6.283), size * rng.uniform(0.55, 0.85)
    _place_piece(mesh, mats["rock"], verts, faces, xf,
                 loc=(math.cos(ang) * d, math.sin(ang) * d, z0 + fh + sl_h * 0.5),
                 sink=sl_h * rng.uniform(0.1, 0.35))

    # 散块 2~4（推到台基外围，避免穿模；扁板状）
    for _ in range(rng.randint(2, 4)):
        s = size * rng.uniform(0.1, 0.2)
        verts, faces = _box_geo(s * 1.2, s, s * 0.6)
        xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283), tilt=rng.uniform(0, 0.5))
        ang, d = rng.uniform(0, 6.283), size * rng.uniform(1.35, 1.7)
        dx, dy = math.cos(ang) * d, math.sin(ang) * d
        if dy > 0:
            dy = -dy
        _place_piece(mesh, mats["rock"], verts, faces, xf,
                     loc=(dx, dy, s * 0.3),
                     sink=size * sink_ratio * rng.uniform(0.3, 0.7))


def make_rubble(rng, mats, mesh, params, sink_ratio):
    """乱石堆：三层堆叠的破碎建筑石块，块块带断面、倾斜压在彼此身上。

    旧版只有 yaw 旋转、全部躺在同一水平面上 → 读成"散落的箱子"。
    现在按 3 层叠：底层围散、中层收拢、顶层压顶，逐块随机倾斜。
    """
    size = params["size"]
    base_z = -size * sink_ratio * 0.5
    tiers = ((0, rng.randint(3, 5), 0.0),
             (1, rng.randint(2, 3), 0.16),
             (2, rng.randint(1, 2), 0.31))
    for (tier, n, zoff) in tiers:
        if n <= 0:
            continue
        for _ in range(n):
            s = size * rng.uniform(0.16, 0.34) * (1.0 - 0.15 * tier)
            verts, faces = _prism_geo(rng, s * rng.uniform(0.85, 1.25),
                                      s * rng.uniform(0.80, 1.20),
                                      s * rng.uniform(0.55, 0.95),
                                      n_sides=rng.choice((4, 5, 6)),
                                      bot_scale=rng.uniform(0.86, 0.98),
                                      top_scale=rng.uniform(0.78, 0.94),
                                      rough=0.14, cap_jitter=0.26)
            # 堆内位置：越上层越靠中心（收拢成堆）
            a = rng.uniform(0, 6.283)
            d = size * (0.42 - 0.13 * tier) * math.sqrt(rng.random())
            x, y = math.cos(a) * d, math.sin(a) * d
            z = base_z + size * zoff + s * rng.uniform(0.15, 0.55)
            xf = _piece_xform(rng, yaw=rng.uniform(0, 6.283),
                              tilt=rng.uniform(0.10, 0.55))
            mesh.add(mats["rock"], [xf(v) for v in verts], faces,
                     loc=(x, y, z), crev=0.25)


# ================================================================ 碎石地（大面积装饰）

def _gravel_stone(rng, kind, s, params):
    """单颗碎石几何，返回 (verts, faces, scale)。

    四种形态都有实厚、都带断口（旧版 shard 是 15:1 薄片，30m 外读成纸屑）：
    plate   碎板：厚板 + 收分 + 崩角，厚宽比 ≈1:2.6，仍能读成"板"却不再是纸片；
    chip    碎砖：4~6 棱柱 + 强抖动，顶面带高差；
    round   圆钝卵石：低模球 + 温和 fBm + 轻度压扁；
    angular 棱角碎石：二十面体 + 强 fBm + 一道浅断面。
    """
    if kind == "plate":
        w = rng.uniform(1.8, 2.9)
        d = rng.uniform(1.0, 1.8)
        t = rng.uniform(0.55, 0.90)
        verts, faces = _prism_geo(rng, w, d, t,
                                  n_sides=rng.choice((4, 5, 5, 6)),
                                  bot_scale=rng.uniform(0.84, 0.96),
                                  top_scale=rng.uniform(0.80, 0.94),
                                  rough=0.15, cap_jitter=0.34)
        verts = _facet_cut(verts, rng, n_cuts=1,
                           reach=rng.uniform(0.74, 0.89), flat_z=0.18)
        for _ in range(rng.randint(1, 3)):
            i = rng.randrange(len(verts))
            verts[i] = (verts[i][0] * rng.uniform(0.70, 0.90),
                        verts[i][1] * rng.uniform(0.70, 0.90), verts[i][2])
        return verts, faces, (s, s, s)

    if kind == "chip":
        verts, faces = _prism_geo(rng, rng.uniform(0.8, 1.3),
                                  rng.uniform(0.7, 1.2), rng.uniform(0.7, 1.15),
                                  n_sides=rng.choice((4, 5, 6)),
                                  bot_scale=rng.uniform(0.80, 0.95),
                                  top_scale=rng.uniform(0.72, 0.92),
                                  rough=0.22, cap_jitter=0.36)
        j = 0.14
        verts = [(co[0] + rng.uniform(-j, j),
                  co[1] + rng.uniform(-j, j),
                  co[2] + rng.uniform(-j, j)) for co in verts]
        return verts, faces, (s, s, s)

    # round / angular：低模球（angular 不做细分，面更少更嶙峋）
    verts0, faces = gt.icosphere_geo(subdiv=1 if kind == "round" else 0)
    if kind == "round":
        amp, freq, sq = rng.uniform(0.10, 0.22), 2.4, rng.uniform(0.72, 0.92)
    else:
        amp, freq, sq = rng.uniform(0.30, 0.48), 1.6, rng.uniform(0.85, 1.12)
    off = Vector((rng.uniform(0, 60), rng.uniform(0, 60), rng.uniform(0, 60)))
    verts = []
    for v in verts0:
        n = Vector(v).normalized()
        d = fbm(n * freq + off, 3, 2.0, 0.5)
        co = n * (1.0 + d * amp)
        co.z *= sq
        verts.append((co.x, co.y, co.z))
    if kind == "angular":
        verts = _facet_cut(verts, rng, n_cuts=1,
                           reach=rng.uniform(0.72, 0.86), flat_z=0.30)
    return verts, faces, (s, s * rng.uniform(0.85, 1.15), s)


def make_gravel_field(rng, mats, mesh, params):
    """大面积装饰性碎石场：多形态 × 幂律尺寸 × 成簇分布，铺满地面。

    多样性来源：
      形态 round/angular/plate/chip 四种，各自独立随机；
      尺寸 幂律分布（绝大多数是小碎块，少量较大）；
      布局 3~6 个聚集中心 + 少量全局散落 → 疏密不均，无网格感；
      朝向 yaw 全随机、圆钝石偏平躺 / 棱角碎屑更随机；
      半埋 随机下沉埋入地面。
    """
    size = params["size"]
    field_r = size * rng.uniform(3.0, 4.0)      # 铺展半径（≈6~8m 见方）

    # 聚集中心：制造疏密不均，避免均匀排列
    centers = []
    for _ in range(rng.randint(3, 6)):
        a = rng.uniform(0.0, 6.283)
        d = field_r * rng.uniform(0.15, 0.85)
        centers.append((math.cos(a) * d, math.sin(a) * d,
                        field_r * rng.uniform(0.45, 0.90)))

    kinds = ["round", "round", "angular", "angular", "plate", "plate", "chip"]
    total = rng.randint(150, 230)

    for _ in range(total):
        # 分布：多数落在簇内（疏密感），少数全局散落
        if rng.random() < 0.75:
            cx, cy, spread = rng.choice(centers)
            rx = (rng.random() + rng.random() + rng.random() - 1.5) / 1.5 * spread
            ry = (rng.random() + rng.random() + rng.random() - 1.5) / 1.5 * spread
            x, y = cx + rx, cy + ry
        else:
            a = rng.uniform(0.0, 6.283)
            d = field_r * math.sqrt(rng.random())
            x, y = math.cos(a) * d, math.sin(a) * d

        # 幂律尺寸：绝大多数是小碎块，少量较大
        t = rng.random() ** 2.4
        s = size * (0.035 + t * rng.uniform(0.10, 0.22)) * rng.uniform(0.85, 1.25)

        kind = rng.choice(kinds)
        verts, faces, scale = _gravel_stone(rng, kind, s, params)

        # 朝向：yaw 全随机；板/砖偏平躺（碎板立起来会像刀片且挡路），卵石略随机
        yaw = rng.uniform(0.0, 6.283)
        if kind == "plate":
            tilt = rng.uniform(0.0, 0.55)
        elif kind == "chip":
            tilt = rng.uniform(0.0, 0.80)
        elif kind == "round":
            tilt = rng.uniform(0.0, 0.40)
        else:
            tilt = rng.uniform(0.0, 0.95)
        tax = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0.0))
        if tax.length < 1e-6:
            tax = Vector((1.0, 0.0, 0.0))
        tax.normalize()
        q = Quaternion(Vector((0.0, 0.0, 1.0)), yaw) @ Quaternion(tax, tilt)
        rv = [tuple(q @ Vector(v)) for v in verts]

        # 半埋入地：制造「嵌在土里」的碎石感（板状沉得更深，只露薄薄一层棱）
        if kind == "plate":
            z = -s * rng.uniform(0.26, 0.52)
        elif kind == "round":
            z = -s * rng.uniform(0.14, 0.34)
        else:
            z = -s * rng.uniform(0.18, 0.42)
        mesh.add(mats["rock"], rv, faces, loc=(x, y, z), scale=scale)


def make_cliff(rng, mats, mesh, params):
    """悬崖岩壁：多层水平岩层竖直堆叠，前立面参差断裂，紫晶嵌于裂隙。

    用于遮挡紫晶高台边缘的裸土坡断面，可沿边缘连续摆放。
    整体约 2.0~2.8m 宽、1.8~2.6m 高、0.8~1.2m 厚；顶面参差、前立面
    有竖向裂隙与层间台阶，紫晶晶体从裂隙中生长突出，崖麓散落碎石。
    """
    size = params["size"]
    n_layers = rng.randint(4, 6)

    cliff_w = size * rng.uniform(2.0, 2.8)
    cliff_h = size * rng.uniform(1.8, 2.6)
    cliff_d = size * rng.uniform(0.8, 1.2)

    layer_h = cliff_h / n_layers
    face_y = cliff_d / 2.0  # 前立面 y 坐标（+Y 面）

    z = 0.0
    for i in range(n_layers):
        t = i / max(1, n_layers - 1)          # 0=底 1=顶
        h = layer_h * rng.uniform(0.90, 1.06)
        # 向上收分 + 逐层宽/深跳变：崖壁有收进与突出，不再是一层层同宽的蛋糕
        taper = 1.0 - 0.16 * t
        w = cliff_w * taper * rng.uniform(0.90, 1.04)
        d = cliff_d * rng.uniform(0.86, 1.10) * (1.0 - 0.10 * t)
        ns = rng.choice((4, 5, 5, 6))
        verts, faces = _prism_geo(rng, w, d, h, n_sides=ns,
                                  bot_scale=rng.uniform(0.94, 1.0),
                                  top_scale=rng.uniform(0.90, 1.0),
                                  rough=0.05, cap_jitter=0.10)

        # 层间水平滑移（岩层错动）：x 错动 + 前后错动（前沿时凸时缩 → 层间投影 shadow line）
        off_x = rng.uniform(-0.10, 0.10) * size
        off_y = rng.uniform(-0.06, 0.10) * size

        # 顶面参差断裂：顶环逐顶点高差
        top_jitter = 0.07 * size
        for idx in [ns + k for k in range(ns)]:
            verts[idx] = (verts[idx][0] + rng.uniform(-top_jitter, top_jitter),
                          verts[idx][1] + rng.uniform(-top_jitter * 0.4, top_jitter * 0.4),
                          verts[idx][2] + rng.uniform(-top_jitter * 0.5, top_jitter * 0.15))

        # 前立面（+Y 半侧顶点）竖向裂隙：把立面掰得参差
        face_jitter = 0.05 * size
        for idx in [k for k, v in enumerate(verts) if v[1] > d * 0.20]:
            verts[idx] = (verts[idx][0] + rng.uniform(-face_jitter, face_jitter),
                          verts[idx][1] + rng.uniform(-face_jitter * 0.35, face_jitter * 0.35),
                          verts[idx][2])

        loc = (off_x, off_y, z + h / 2)
        mesh.add(mats["rock"], verts, faces, loc=loc, crev=0.15 + 0.25 * t)
        z += h * rng.uniform(0.93, 0.97)  # 层间重叠留微台阶

    # 紫晶嵌于前立面裂隙
    if mats.get("crystal"):
        n_crystals = rng.randint(5, 9)
        for _ in range(n_crystals):
            cx = rng.uniform(-cliff_w * 0.42, cliff_w * 0.42)
            cz = rng.uniform(0.15, cliff_h * 0.85)
            s = rng.uniform(0.08, 0.20) * size
            # 晶体一半嵌在岩体内，一半突出前立面
            loc = (cx, face_y - s * 0.5, cz)
            cverts, cfaces = _orient_octa((0, 1, 0))
            yaw = rng.uniform(-0.35, 0.35)
            q = Quaternion(Vector((0, 0, 1)), yaw)
            cverts = [tuple(q @ Vector(v)) for v in cverts]
            mesh.add(mats["crystal"], cverts, cfaces,
                     loc=loc, scale=(s, s, s * rng.uniform(2.2, 3.8)))

    # 崖麓碎石（talus）：前立面底部散落小碎石，遮断面接缝
    n_talus = rng.randint(3, 6)
    for _ in range(n_talus):
        s = size * rng.uniform(0.08, 0.20)
        verts, faces = _displace_icosphere(rng, params)
        x = rng.uniform(-cliff_w * 0.45, cliff_w * 0.45)
        y = face_y + rng.uniform(0.0, 0.35) * size
        # 随机倾斜（滚落感）
        tilt_axis = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)).normalized()
        tilt_q = Quaternion(tilt_axis, rng.uniform(-0.4, 0.4))
        rmat = tilt_q.to_matrix()
        rv = [tuple(rmat @ Vector(v)) for v in verts]
        mesh.add(mats["rock"], rv, faces, loc=(x, y, s * 0.3), scale=(s, s, s))


# ================================================================ 主流程

def _aim_flat_camera(span):
    """碎石地等扁平大铺面：抬高相机做 3/4 俯视，展示铺展疏密。

    复用 setup_camera_lights 建好的灯光，仅重定位相机（近水平取景会让
    扁平地块缩成一条边）。
    """
    cam = bpy.context.scene.camera
    if cam is None:
        return
    elev = math.radians(34.0)
    dist = span * 1.35
    cam.location = (-math.cos(elev) * dist, -math.cos(elev) * dist,
                    math.sin(elev) * dist + 0.15)
    target = Vector((0.0, 0.0, 0.02))
    cam.rotation_euler = (target - cam.location).to_track_quat("-Z", "Y").to_euler()


def build_rock(seed, variant_key, render_path=None, export_path=None):
    global PARAMS
    v = VARIANTS[variant_key]
    p = copy.deepcopy(BASE_PARAMS)
    p.update(v["shape"])
    p["subdiv"] = v["subdiv"]
    PARAMS = p

    t0 = time.time()
    rng = random.Random(seed)
    _set_rng(rng)      # 让 _box_geo/_slab_geo 就地长出生断面
    print(f"[rock] variant={variant_key}({v['label']}) seed={seed}")

    gt.clear_scene()
    mats = build_materials(v)

    mesh = ColoredMeshBatch()
    size = p["size"]

    if v.get("layers"):
        make_shale(rng, mats, mesh, p)
    elif v.get("cluster"):
        make_pebble_cluster(rng, mats, mesh, p)
    elif v.get("pillar"):
        make_pillar(rng, mats, mesh, p)
    elif v.get("arch"):
        make_arch(rng, mats, mesh, p)
    elif v.get("obelisk"):
        make_obelisk(rng, mats, mesh, p)
    elif v.get("wall"):
        make_wall(rng, mats, mesh, p)
    elif v.get("stairs"):
        make_stairs(rng, mats, mesh, p)
    elif v.get("stone_circle"):
        make_stone_circle(rng, mats, mesh, p)
    elif v.get("gravel"):
        make_gravel_field(rng, mats, mesh, p)
    elif v.get("cliff"):
        make_cliff(rng, mats, mesh, p)
    elif v.get("broken"):
        bt = v["broken"]
        sr = v.get("sink", 0.25)
        if bt == "pillar":
            make_broken_pillar(rng, mats, mesh, p, sr)
        elif bt == "arch":
            make_broken_arch(rng, mats, mesh, p, sr)
        elif bt == "obelisk":
            make_broken_obelisk(rng, mats, mesh, p, sr)
        elif bt == "base":
            make_ruin_base(rng, mats, mesh, p, sr)
        elif bt == "rubble":
            make_rubble(rng, mats, mesh, p, sr)
    else:
        verts, faces = _displace_icosphere(rng, p)
        if v.get("ore"):
            make_ore_rock(rng, mats, mesh, p, verts, faces, v["ore"])
        else:
            mesh.add(mats["rock"], verts, faces, scale=(size, size, size))
            if v.get("moss"):
                add_moss_patches(rng, mats, mesh, verts, faces, size)
            if v.get("crystals"):
                add_crystals(rng, mats, mesh, verts, faces, size, v["crystals"])

    # flush + 描边
    for obj in mesh.flush():
        key = obj.data.materials[0].name if obj.data.materials else ""
        if key == "RK_Moss":
            gt.add_inverted_hull(obj, mats["outline"], p["outline_moss"])
        elif key in ("RK_Crystal", "RK_Ore"):
            gt.add_inverted_hull(obj, mats["outline"], p["outline_rock"] * 0.4)
        elif key in ("RK_RuneGlow", "RK_RuneDead"):
            # 符文字块细小，描边须远细于岩体，否则被黑边吞没
            gt.add_inverted_hull(obj, mats["outline"], p["outline_rock"] * 0.22)
        else:
            gt.add_inverted_hull(obj, mats["outline"], p["outline_rock"])

    # 量尺寸
    minx = miny = minz = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or "RK_Ground" in obj.name:
            continue
        n_vert += len(obj.data.vertices)
        for vc in obj.data.vertices:
            q = obj.matrix_world @ vc.co
            minx = min(minx, q.x); maxx = max(maxx, q.x)
            miny = min(miny, q.y); maxy = max(maxy, q.y)
            minz = min(minz, q.z); maxz = max(maxz, q.z)

    n_obj = len(bpy.context.scene.objects)
    span = max(maxx - minx, maxy - miny)
    print(f"[rock] objects={n_obj} verts={n_vert} "
          f"size={maxx - minx:.2f}x{maxy - miny:.2f}x{maxz - minz:.2f}m")

    if render_path:
        ground_r = max(span * 0.8, 1.2) + 6.0
        gt.add_ground(mats, mesh, ground_r)
        [o for o in mesh.flush()]
        gt.setup_camera_lights(maxz, span)
        if v.get("gravel"):
            _aim_flat_camera(span)
        gt.render_preview(render_path)
        print(f"[rock] rendered {render_path}")
        for obj in list(bpy.context.scene.objects):
            if "RK_Ground" in obj.name or obj.type in ("CAMERA", "LIGHT"):
                bpy.data.objects.remove(obj, do_unlink=True)

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "RK_Ground" in obj.name:
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)), exist_ok=True)
        gt.flatten_vcol_for_export()
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[rock] exported {export_path}")

    print(f"[rock] done in {time.time() - t0:.1f}s")
    return dict(variant=variant_key, seed=seed,
                w=round(maxx - minx, 2), d=round(maxy - miny, 2),
                h=round(maxz - minz, 2), verts=n_vert)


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
                print(f"[rock] unknown --variant {variant!r}; "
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
        outdir = os.path.normpath(os.path.join(script_dir, "..", "previews", "rock"))

    results = []
    if do_all:
        keys = list(VARIANTS.keys())
        if variant and variant in VARIANTS:
            keys = [variant]
        for k in range(len(keys)):
            results.append(build_rock(
                seed + k * 101, keys[k],
                render_path=os.path.join(outdir, f"rock_{keys[k]}.png")))
        print("\n[rock] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<4} "
                  f"seed={r['seed']:<5} {r['w']}x{r['d']}x{r['h']}m "
                  f"verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "boulder"
        results.append(build_rock(seed, variant,
                                  render_path=render_path,
                                  export_path=export_path))


if __name__ == "__main__":
    main()
