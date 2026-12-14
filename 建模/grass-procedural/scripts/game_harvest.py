"""可采集资源植物生成器 — 采集前/采集后双状态 · 与草/树同一套饥荒描边管线。

每种植物生成两个模型：
    full     采集前：果实/发光/晶穗/花朵等资源标志齐全，色彩饱满
    depleted 采集后：资源消失，只剩根茬/残杆/土坑，颜色枯败

游戏里采集时直接切换模型即可。默认渲染对比图（左=采集前，右=采集后）。

变体：
    berry       赤珠丛（浆果灌木 → 摘空枯黄）
    shroom      荧光菇簇（发光蘑菇 → 只剩根茬）
    crystalreed 晶穗苇（紫晶穗高苇 → 收割短茬）
    nectar      蜜露花（大花+花苞 → 垂头残茎）
    bulb        露光球茎（发光球茎 → 拔走留坑）

运行：
    blender --background --factory-startup --python game_harvest.py -- --all
    blender --background --factory-startup --python game_harvest.py -- --variant berry --state full --export out.glb
    blender --background --factory-startup --python game_harvest.py -- --variant berry --render cmp.png   # 对比图
"""

import importlib.util
import math
import os
import random
import sys
import time

import bpy
from mathutils import Matrix, Vector

# ---- 导入同目录草管线的共享设施（MeshBatch/叶片/描边/渲染）
_HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location(
    "game_grass", os.path.join(_HERE, "game_grass.py"))
gg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gg)

GROUND_COLOR = (0.36, 0.38, 0.25)
LEAF_P = dict(segs=6, bend=0.30, droop=0.10, sway=0.05, twist=0.7)

# ================================================================ 基础几何

def tube_geo(pts, radii, sides=7, caps=True):
    """沿折线的圆台管（茎/柄），pts 与 radii 等长。"""
    n = len(pts)
    pts = [Vector(p) for p in pts]
    frames = []
    for i in range(n):
        if i == 0:
            t = pts[1] - pts[0]
        elif i == n - 1:
            t = pts[-1] - pts[-2]
        else:
            t = pts[i + 1] - pts[i - 1]
        t = t.normalized() if t.length > 1e-9 else Vector((0, 0, 1))
        ref = Vector((0, 0, 1)) if abs(t.z) < 0.9 else Vector((1, 0, 0))
        nrm = t.cross(ref).normalized()
        bnr = t.cross(nrm).normalized()
        frames.append((nrm, bnr))

    verts, faces = [], []
    for i, p in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            a = 2.0 * math.pi * j / sides
            off = nrm * (math.cos(a) * r) + bnr * (math.sin(a) * r)
            verts.append(tuple(p + off))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            a = i * sides + j
            b = i * sides + j2
            c = (i + 1) * sides + j2
            d = (i + 1) * sides + j
            faces.append((a, b, c, d))
    if caps:
        c0 = len(verts)
        verts.append(tuple(pts[0]))
        for j in range(sides):
            faces.append((c0, (j + 1) % sides, j))
        c1 = len(verts)
        verts.append(tuple(pts[-1]))
        rb = (n - 1) * sides
        for j in range(sides):
            faces.append((c1, rb + j, rb + (j + 1) % sides))
    return verts, faces


def dome_geo(rings=3, lon=8):
    """半球穹顶（菌盖），含平底面。"""
    verts = [(0.0, 0.0, 1.0)]
    for i in range(1, rings + 1):
        th = (math.pi * 0.5) * i / rings
        for j in range(lon):
            ph = 2.0 * math.pi * j / lon
            verts.append((math.sin(th) * math.cos(ph),
                          math.sin(th) * math.sin(ph),
                          math.cos(th)))
    faces = []
    for j in range(lon):
        faces.append((0, 1 + j, 1 + (j + 1) % lon))
    for i in range(rings - 1):
        r0 = 1 + i * lon
        r1 = 1 + (i + 1) * lon
        for j in range(lon):
            j2 = (j + 1) % lon
            faces.append((r0 + j, r1 + j, r1 + j2, r0 + j2))
    bc = len(verts)
    verts.append((0.0, 0.0, 0.0))
    rb = 1 + (rings - 1) * lon
    for j in range(lon):
        faces.append((bc, rb + (j + 1) % lon, rb + j))
    return verts, faces


def blob_geo(rng, lat=4, lon=8, jitter=0.10):
    """径向微抖动的球（灌木叶团），保持圆润避免描边刺穿。"""
    v0, f0 = gg.sphere_geo(lat, lon)
    out = []
    for p in v0:
        k = 1.0 + rng.uniform(-jitter, jitter)
        out.append((p[0] * k, p[1] * k, p[2] * k))
    return out, f0


def disc_geo(r, n=16, z=0.0):
    """水平圆盘（土坑），法线朝上。"""
    verts = [(0.0, 0.0, z)]
    for j in range(n):
        a = 2.0 * math.pi * j / n
        verts.append((math.cos(a) * r, math.sin(a) * r, z))
    faces = []
    for j in range(n):
        faces.append((0, 1 + j, 1 + (j + 1) % n))
    return verts, faces


_PETAL = None

def add_big_flower(mesh, mats, loc, rng, s=0.10, petals=6):
    """资源大花：杯状上扬花瓣 + 高出台的发光花芯。"""
    global _PETAL
    if _PETAL is None:
        _PETAL = gg.sphere_geo(lat=2, lon=6)
    v0, f0 = _PETAL
    mesh.add(mats["flower_c"], v0, f0,
             loc=(loc[0], loc[1], loc[2] + s * 0.30),
             scale=(s * 0.32, s * 0.32, s * 0.30))
    spin = rng.uniform(0.0, 6.283)
    for k in range(petals):
        a = spin + 2.0 * math.pi * k / petals + rng.uniform(-0.06, 0.06)
        lift = rng.uniform(0.55, 0.85)
        ms = (Matrix.Rotation(a, 4, 'Z') @ Matrix.Rotation(-lift, 4, 'Y')
              @ Matrix.Scale(s * 0.62, 4, (1, 0, 0))
              @ Matrix.Scale(s * 0.50, 4, (0, 1, 0))
              @ Matrix.Scale(s * 0.18, 4, (0, 0, 1)))
        off = Vector((math.cos(a), math.sin(a), 0.0)) * (s * 0.26)
        off.z = s * 0.16
        tv = [tuple(ms @ Vector(vx) + Vector(loc) + off) for vx in v0]
        mesh.add(mats["flower_p"], tv, f0)


def add_leaves(mesh, mat, rng, n, h_range, width, tilt_range,
               z0=0.0, spread=0.03):
    """通用基生叶丛（复用草叶片几何）。"""
    for i in range(n):
        a = 2.0 * math.pi * i / n + rng.uniform(-0.25, 0.25)
        h = rng.uniform(*h_range)
        v0, f0, _ = gg.blade_geometry(rng, h, width, LEAF_P)
        tilt = rng.uniform(*tilt_range)
        v0 = gg.transform_points(v0, tilt, a)
        ba = a + rng.uniform(-0.6, 0.6)
        bd = rng.random() * spread
        v0 = [(x + math.cos(ba) * bd, y + math.sin(ba) * bd, z + z0)
              for x, y, z in v0]
        mesh.add(mat, v0, f0)


# ================================================================ 变体构建（state: full / depleted）

def torn_tip_geo(rng, r, z, n=5):
    """残柄/断杆的断口：一圈参差不齐的上沿 + 中心凹芯。
    5~6 个三角，近距离能读成“被指断/割断”而不是平整端面。"""
    verts, faces = [], []
    for i in range(n):
        a = 2.0 * math.pi * i / n + rng.uniform(-0.25, 0.25)
        rr = r * rng.uniform(0.65, 1.05)
        verts.append((math.cos(a) * rr, math.sin(a) * rr,
                      z + rng.uniform(0.0, 1.1) * r))
    ci = len(verts)
    verts.append((0.0, 0.0, z - r * 0.45))
    for i in range(n):
        faces.append((i, (i + 1) % n, ci))
    return verts, faces


def cap_frag_geo(rng, r, n=5):
    """伞盖碎块：厚薄不均的小棱柱（顶面参差），躺在地上读作“被掰下的盖”。"""
    top, bot = [], []
    for i in range(n):
        a = 2.0 * math.pi * i / n + rng.uniform(-0.30, 0.30)
        rr = r * rng.uniform(0.55, 1.0)
        top.append((math.cos(a) * rr, math.sin(a) * rr,
                    r * rng.uniform(0.10, 0.30)))
        bot.append((math.cos(a) * rr * 0.92, math.sin(a) * rr * 0.92,
                    -r * 0.10))
    vs = top + bot
    fs = [tuple(range(n)), tuple(range(2 * n - 1, n - 1, -1))]
    for i in range(n):
        j = (i + 1) % n
        fs.append((i, j, n + j, n + i))
    return vs, fs


def add_pedicel(mesh, M, root, tip, r0=0.0050):
    """果横/花柄：根粗尖细的 3 边细管，中段微弯（不是直牙签）。"""
    mid = ((root[0] + tip[0]) * 0.5, (root[1] + tip[1]) * 0.5,
           (root[2] + tip[2]) * 0.5 + abs(tip[0] - root[0]) * 0.12)
    mesh.add(M["stem"], *tube_geo([root, mid, tip],
                                  [r0, r0 * 0.82, r0 * 0.62], sides=3,
                                  caps=True))


def build_berry(rng, mesh, M, state):
    """赤珠丛：双层叶团灌木（下团贴地）+ 外挂红浆果；采集后只剩空柄与断口。"""
    full = state == "full"
    shrink = 1.0 if full else 0.85
    blobs = []
    # 下层：4~5 大团，贴地成环
    n_low = rng.randint(4, 5)
    for i in range(n_low):
        a = 2.0 * math.pi * i / n_low + rng.uniform(-0.3, 0.3)
        r = rng.uniform(0.08, 0.15)
        s = rng.uniform(0.13, 0.17) * shrink
        z = s * rng.uniform(0.55, 0.75)
        v0, f0 = blob_geo(rng)
        sc = (s, s * rng.uniform(0.85, 1.0), s * 0.78)
        blobs.append((a, r, z, sc))
        mesh.add(M["leaf"], v0, f0,
                 loc=(math.cos(a) * r, math.sin(a) * r, z),
                 scale=sc, rz=rng.uniform(0, 6.283))
    # 上层：2~3 小团，堆在中心
    n_top = rng.randint(2, 3)
    for i in range(n_top):
        a = 2.0 * math.pi * i / n_top + rng.uniform(0.0, 1.0)
        r = rng.uniform(0.0, 0.08)
        s = rng.uniform(0.10, 0.13) * shrink
        z = (rng.uniform(0.24, 0.32) + s * 0.5) * shrink
        v0, f0 = blob_geo(rng)
        sc = (s, s * rng.uniform(0.85, 1.0), s * 0.78)
        blobs.append((a, r, z, sc))
        mesh.add(M["leaf"], v0, f0,
                 loc=(math.cos(a) * r, math.sin(a) * r, z),
                 scale=sc, rz=rng.uniform(0, 6.283))
    # 果/残柄共用同一批果柄位置 → 两态差异=“被摘”而不是“变少”
    clusters = []
    for _ in range(rng.randint(10, 13)):
        a, r, z, sc = rng.choice(blobs)
        r0 = r + sc[0] * rng.uniform(0.18, 0.38)      # 柄根埋在叶团里
        # 采空态的柄要更长、更朝上：光柄在天空底上描出“被摘光”的剪影
        r1 = r + sc[0] * (rng.uniform(1.05, 1.22) if full
                          else rng.uniform(1.28, 1.48))
        bz = z + sc[2] * rng.uniform(-0.25, 0.35)
        root = (math.cos(a) * r0, math.sin(a) * r0, bz)
        rise = rng.uniform(0.15, 0.55) if full else rng.uniform(0.70, 1.05)
        tip = (math.cos(a) * r1, math.sin(a) * r1, bz + (r1 - r0) * rise)
        clusters.append((root, tip))
    if full:
        # 浆果成串挂在叶团外缘（半露在外，清晰可读），每串有自己的柄
        for root, tip in clusters:
            add_pedicel(mesh, M, root, tip)
            for _k in range(rng.randint(2, 3)):
                s = rng.uniform(0.020, 0.028)
                mesh.add(M["berry"], *gg.sphere_geo(3, 6),
                         loc=(tip[0] + rng.uniform(-0.018, 0.018),
                              tip[1] + rng.uniform(-0.018, 0.018),
                              tip[2] + rng.uniform(-0.014, 0.014)),
                         scale=(s, s, s))
    else:
        # 被摘过的痕迹：柄还在，尖端是断口；零星干瘪果掉在地上
        for root, tip in clusters:
            add_pedicel(mesh, M, root, tip)
            mesh.add(M["stem"], *torn_tip_geo(rng, 0.0044, 0.0), loc=tip)
        for _ in range(rng.randint(2, 3)):
            a = rng.uniform(0, 6.283)
            d = rng.uniform(0.10, 0.22)
            s = 0.011
            mesh.add(M["berry"], *gg.sphere_geo(3, 6),
                     loc=(math.cos(a) * d, math.sin(a) * d, s * 0.6),
                     scale=(s, s, s * 0.65))


def build_shroom(rng, mesh, M, state):
    """荧光菇簇：发光伞盖蘑菇群；采集后只剩 2~3 个矮根茬。"""
    full = state == "full"
    if full:
        n = rng.randint(4, 6)
        for i in range(n):
            a = 2.0 * math.pi * i / n + rng.uniform(-0.4, 0.4)
            d = rng.uniform(0.02, 0.16)
            x, y = math.cos(a) * d, math.sin(a) * d
            h = rng.uniform(0.12, 0.38) * (1.2 - 0.8 * d)
            r_st = rng.uniform(0.018, 0.030)
            lean = rng.uniform(0.0, 0.18)
            pts = [(x, y, 0.0),
                   (x + math.cos(a) * lean * h * 0.5,
                    y + math.sin(a) * lean * h * 0.5, h * 0.55),
                   (x + math.cos(a) * lean * h,
                    y + math.sin(a) * lean * h, h)]
            mesh.add(M["stem"], *tube_geo(
                pts, [r_st, r_st * 0.9, r_st * 0.8], sides=7))
            r_cap = rng.uniform(0.040, 0.075)
            mesh.add(M["cap"], *dome_geo(3, 8), loc=pts[-1],
                     scale=(r_cap, r_cap, r_cap * 0.72))
            # 伞盖上的发光孢子点（小面积发光在日光下才可读）
            for _ in range(rng.randint(4, 7)):
                th = rng.uniform(0.15, 1.1)
                ph = rng.uniform(0, 6.283)
                dot_loc = (pts[-1][0] + r_cap * math.sin(th) * math.cos(ph) * 0.92,
                           pts[-1][1] + r_cap * math.sin(th) * math.sin(ph) * 0.92,
                           pts[-1][2] + r_cap * 0.72 * math.cos(th) * 0.92)
                s = rng.uniform(0.006, 0.010)
                mesh.add(M["dot"], *gg.sphere_geo(2, 5), loc=dot_loc,
                         scale=(s, s, s))
    else:
        # 被采：只剩根茬 + 断口 + 地上散落的伞盖碎块
        n_st = rng.randint(2, 3)
        for i in range(n_st):
            a = 2.0 * math.pi * i / n_st + rng.uniform(-0.5, 0.5)
            d = rng.uniform(0.05, 0.15)
            x, y = math.cos(a) * d, math.sin(a) * d
            h = rng.uniform(0.045, 0.095)
            r_st = rng.uniform(0.020, 0.030)
            mesh.add(M["stem"], *tube_geo(
                [(x, y, 0.0), (x, y, h * 0.62), (x, y, h)],
                [r_st, r_st * 0.92, r_st * 0.74], sides=7))
            mesh.add(M["stem"], *torn_tip_geo(rng, r_st * 0.80, h),
                     loc=(x, y, 0.0))
        for _ in range(rng.randint(2, 3)):
            a = rng.uniform(0, 6.283)
            d = rng.uniform(0.10, 0.20)
            mesh.add(M["cap_frag"], *cap_frag_geo(rng, rng.uniform(0.016, 0.026)),
                     loc=(math.cos(a) * d, math.sin(a) * d, 0.003))


def build_crystalreed(rng, mesh, M, state):
    """晶穗苇：高苇秆 + 顶端紫晶穗；采集后割剩 25% 短茬。"""
    full = state == "full"
    n = rng.randint(7, 9)
    for i in range(n):
        a = 2.0 * math.pi * i / n + rng.uniform(-0.3, 0.3)
        d = rng.uniform(0.01, 0.10)
        x, y = math.cos(a) * d, math.sin(a) * d
        h = rng.uniform(0.55, 0.90)
        if not full:
            h *= rng.uniform(0.20, 0.30)
        bend = rng.uniform(0.02, 0.10)
        pts = [(x, y, 0.0),
               (x + math.cos(a) * bend * h * 0.4,
                y + math.sin(a) * bend * h * 0.4, h * 0.5),
               (x + math.cos(a) * bend * h, y + math.sin(a) * bend * h, h)]
        r = rng.uniform(0.006, 0.010)
        mesh.add(M["stem"], *tube_geo(pts, [r, r * 0.8, r * 0.55], sides=5))
        if full:
            s = rng.uniform(0.016, 0.024)
            top = pts[-1]
            mesh.add(M["crystal"], *gg.octa_geo(),
                     loc=(top[0], top[1], top[2] + s * 1.8),
                     scale=(s, s, s * 3.0), rz=rng.uniform(0, 6.283))
    add_leaves(mesh, M["leaf"], rng,
               rng.randint(3, 5) if full else rng.randint(2, 3),
               (0.15, 0.25), 0.010, (0.5, 0.9))


def build_nectar(rng, mesh, M, state):
    """蜜露花：基生叶丛 + 高茎顶大花 + 侧蕾；采集后花失、茎垂头。"""
    full = state == "full"
    add_leaves(mesh, M["leaf"], rng, rng.randint(6, 8),
               (0.22, 0.38), 0.016, (0.5, 0.9))
    h_stem = 0.50
    if full:
        pts = [(0.0, 0.0, 0.0), (0.04, 0.02, h_stem * 0.5),
               (0.06, 0.03, h_stem)]
    else:
        pts = [(0.0, 0.0, 0.0), (0.03, 0.02, h_stem * 0.35),
               (0.09, 0.05, h_stem * 0.55)]   # 垂头折弯
    mesh.add(M["stem"], *tube_geo(pts, [0.009, 0.008, 0.006], sides=6))
    if full:
        add_big_flower(mesh, M, pts[-1], rng, s=0.10)
        mesh.add(M["stem"], *tube_geo(
            [(0.0, 0.0, 0.02), (-0.06, 0.03, 0.12), (-0.10, 0.06, 0.19)],
            [0.006, 0.005, 0.004], sides=6))
        mesh.add(M["bud"], *gg.octa_geo(), loc=(-0.10, 0.06, 0.21),
                 scale=(0.018, 0.018, 0.034))
    else:
        mesh.add(M["bud"], *gg.octa_geo(), loc=pts[-1],
                 scale=(0.012, 0.012, 0.020))


def build_bulb(rng, mesh, M, state):
    """露光球茎：半埋发光球茎 + 顶生叶；采集后拔走留坑 + 散叶。"""
    full = state == "full"
    if full:
        r = rng.uniform(0.09, 0.12)
        mesh.add(M["bulb"], *gg.sphere_geo(4, 8), loc=(0.0, 0.0, r * 0.38),
                 scale=(r, r, r * 0.85))
        # 球茎表面的魔光斑点
        for _ in range(rng.randint(3, 5)):
            th = rng.uniform(0.2, 1.2)
            ph = rng.uniform(0, 6.283)
            spot_loc = (r * math.sin(th) * math.cos(ph) * 0.96,
                        r * math.sin(th) * math.sin(ph) * 0.96,
                        r * 0.38 + r * 0.85 * math.cos(th) * 0.96)
            s = rng.uniform(0.007, 0.011)
            mesh.add(M["spot"], *gg.sphere_geo(2, 5), loc=spot_loc,
                     scale=(s, s, s))
        n = rng.randint(5, 7)
        for i in range(n):
            a = 2.0 * math.pi * i / n + rng.uniform(-0.2, 0.2)
            h = rng.uniform(0.18, 0.30)
            v0, f0, _ = gg.blade_geometry(rng, h, 0.018, LEAF_P)
            v0 = gg.transform_points(v0, rng.uniform(0.25, 0.55), a)
            v0 = [(x, y, z + r * 0.7) for x, y, z in v0]
            mesh.add(M["leaf"], v0, f0)
    else:
        mesh.add(M["pit"], *disc_geo(0.13, n=16, z=0.012))
        # 坑里残留的断根尖
        for _ in range(2):
            a = rng.uniform(0, 6.283)
            d = rng.uniform(0.0, 0.05)
            s = rng.uniform(0.010, 0.016)
            mesh.add(M["pit"], *gg.octa_geo(),
                     loc=(math.cos(a) * d, math.sin(a) * d, 0.018),
                     scale=(s, s, s * 1.4), rz=rng.uniform(0, 6.283))
        for _ in range(rng.randint(2, 3)):
            a = rng.uniform(0, 6.283)
            h = rng.uniform(0.15, 0.24)
            v0, f0, _ = gg.blade_geometry(rng, h, 0.016, LEAF_P)
            v0 = gg.transform_points(v0, rng.uniform(1.1, 1.4), a)
            d = rng.uniform(0.06, 0.13)
            v0 = [(x + math.cos(a) * d, y + math.sin(a) * d, z)
                  for x, y, z in v0]
            mesh.add(M["leaf"], v0, f0)


# ================================================================ 变体定义

def _glow(color, strength):
    return dict(color=color, rough=0.45, emission=color, strength=strength)


VARIANTS = dict(
    berry=dict(
        label="赤珠丛",
        build=build_berry,
        outline=dict(leaf=0.003, berry=0.0035),
        smooth=("leaf", "berry"),
        colors=dict(
            full=dict(stem=(0.34, 0.38, 0.18), leaf=(0.30, 0.44, 0.20),
                      berry=(0.62, 0.08, 0.14)),
            depleted=dict(stem=(0.35, 0.27, 0.16),
                          leaf=(0.46, 0.42, 0.22),
                          berry=(0.32, 0.12, 0.12)),
        ),
    ),
    shroom=dict(
        label="荧光菇簇",
        build=build_shroom,
        outline=dict(stem=0.005, cap=0.005),
        smooth=("stem", "cap"),
        colors=dict(
            full=dict(stem=(0.66, 0.72, 0.76), cap=(0.20, 0.32, 0.78),
                      dot=_glow((0.55, 0.85, 1.00), 1.0)),
            depleted=dict(stem=(0.42, 0.35, 0.28), cap_frag=(0.24, 0.30, 0.44)),
        ),
    ),
    crystalreed=dict(
        label="晶穗苇",
        build=build_crystalreed,
        outline=dict(stem=0.003, leaf=0.003),
        smooth=("stem",),
        colors=dict(
            full=dict(stem=(0.30, 0.44, 0.38), leaf=(0.26, 0.38, 0.34),
                      crystal=_glow((0.24, 0.07, 0.55), 1.0)),
            depleted=dict(stem=(0.44, 0.40, 0.25), leaf=(0.40, 0.38, 0.24)),
        ),
    ),
    nectar=dict(
        label="蜜露花",
        build=build_nectar,
        outline=dict(leaf=0.0035, stem=0.004, flower_p=0.004, bud=0.004),
        smooth=("stem", "flower_c"),
        colors=dict(
            full=dict(leaf=(0.30, 0.44, 0.22), stem=(0.36, 0.46, 0.24),
                      flower_p=(0.92, 0.52, 0.62), bud=(0.80, 0.44, 0.52),
                      flower_c=_glow((0.95, 0.68, 0.22), 1.0)),
            depleted=dict(leaf=(0.44, 0.42, 0.24), stem=(0.42, 0.38, 0.24),
                          bud=(0.46, 0.38, 0.28)),
        ),
    ),
    bulb=dict(
        label="露光球茎",
        build=build_bulb,
        outline=dict(leaf=0.0035),
        smooth=("bulb",),
        colors=dict(
            full=dict(leaf=(0.32, 0.46, 0.22),
                      bulb=_glow((0.70, 0.36, 0.10), 0.8),
                      spot=_glow((1.00, 0.85, 0.45), 1.0)),
            depleted=dict(leaf=(0.45, 0.40, 0.24), pit=(0.15, 0.11, 0.07)),
        ),
    ),
)

# ================================================================ 构建流程

def build_materials(key, state):
    v = VARIANTS[key]
    mats = {}
    for part, spec in v["colors"][state].items():
        name = f"HV_{key}_{state}_{part}"
        if isinstance(spec, dict):
            mats[part] = gg.make_mat(
                name, spec["color"], spec.get("rough", 0.85),
                emission=spec.get("emission"),
                emission_strength=spec.get("strength", 1.0))
        else:
            mats[part] = gg.make_mat(name, spec, 0.85)
    mats["ground"] = gg.make_mat(f"HV_{key}_{state}_ground", GROUND_COLOR, 0.95)
    outline = gg.make_mat("HV_Outline", (0.02, 0.02, 0.02, 1.0), rough=1.0,
                          emission=(0.02, 0.02, 0.02, 1.0),
                          emission_strength=1.0)
    outline.use_backface_culling = True
    mats["outline"] = outline
    return mats


def build_one(key, state, seed, xoff=0.0):
    """构建单状态模型，返回 (maxz, span, n_vert, objs)。"""
    v = VARIANTS[key]
    rng = random.Random(seed)
    mats = build_materials(key, state)
    mesh = gg.MeshBatch()
    v["build"](rng, mesh, mats, state)

    objs = mesh.flush()
    smooth_parts = v.get("smooth", ())
    for obj in objs:
        part = obj.data.materials[0].name.split("_")[-1] \
            if obj.data.materials else ""
        if part in smooth_parts:
            for poly in obj.data.polygons:
                poly.use_smooth = True
        if part in v["outline"]:
            gg.add_inverted_hull(obj, mats["outline"], v["outline"][part])
        if xoff:
            obj.location.x += xoff

    minx = miny = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in objs:
        obj.data.update()
        n_vert += len(obj.data.vertices)
        ox = obj.location.x
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x + ox); maxx = max(maxx, co.x + ox)
            miny = min(miny, co.y); maxy = max(maxy, co.y)
            maxz = max(maxz, co.z)
    span = max(maxx - minx, maxy - miny)
    return maxz, span, n_vert, objs


def setup_camera_lights(bbox_z, span_xy):
    """紧凑取景相机 + 与草管线一致的双太阳灯 + 渐变天光。"""
    cam_data = bpy.data.cameras.new("HV_Cam")
    cam_data.lens = 50.0
    cam_data.clip_start = 0.03
    cam_data.clip_end = 100.0
    cam = bpy.data.objects.new("HV_Cam", cam_data)
    bpy.context.scene.collection.objects.link(cam)
    dist = max(span_xy, bbox_z) * 1.35 + 0.35
    a = math.radians(20.0)
    cam.location = (math.cos(a) * dist, math.sin(a) * dist,
                    bbox_z * 0.60 + 0.10)
    target = Vector((0.0, 0.0, bbox_z * 0.42))
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.camera = cam

    sun_data = bpy.data.lights.new("HV_Sun", type="SUN")
    sun_data.energy = 4.2
    sun_data.color = (1.0, 0.92, 0.78)
    sun = bpy.data.objects.new("HV_Sun", sun_data)
    sun.rotation_euler = (math.radians(32), 0.0, math.radians(35))
    bpy.context.scene.collection.objects.link(sun)

    fill_data = bpy.data.lights.new("HV_Fill", type="SUN")
    fill_data.energy = 1.2
    fill_data.color = (0.65, 0.78, 1.0)
    fill = bpy.data.objects.new("HV_Fill", fill_data)
    fill.rotation_euler = (math.radians(50), 0.0, math.radians(-145))
    bpy.context.scene.collection.objects.link(fill)

    w = bpy.context.scene.world
    if w is None:
        w = bpy.data.worlds.new("HV_World")
        bpy.context.scene.world = w
    w.use_nodes = True
    nt = w.node_tree
    bg = nt.nodes.get("Background")
    tex = nt.nodes.new("ShaderNodeTexGradient")
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].color = (0.42, 0.58, 0.82, 1.0)
    ramp.color_ramp.elements[1].color = (0.88, 0.84, 0.78, 1.0)
    nt.links.new(tex.outputs["Color"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bg.inputs[0])
    bg.inputs[1].default_value = 1.0
    mapping = nt.nodes.new("ShaderNodeMapping")
    coord = nt.nodes.new("ShaderNodeTexCoord")
    nt.links.new(coord.outputs["Generated"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], tex.inputs["Vector"])


def add_ground_disc(radius):
    m = gg.make_mat("HV_Ground", GROUND_COLOR, 0.95)
    mesh = gg.MeshBatch()
    gg.add_ground({"ground": m}, mesh, radius)
    return mesh.flush()


def measure_all(objs):
    minx = miny = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in objs:
        if obj.type != "MESH":
            continue
        obj.data.update()
        n_vert += len(obj.data.vertices)
        off = obj.location
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x + off.x); maxx = max(maxx, co.x + off.x)
            miny = min(miny, co.y + off.y); maxy = max(maxy, co.y + off.y)
            maxz = max(maxz, co.z + off.z)
    return maxz, max(maxx - minx, maxy - miny), n_vert


def run_plant(key, seed, state=None, render_path=None, export_path=None):
    """state=None → 对比模式（左 full 右 depleted）。"""
    t0 = time.time()
    v = VARIANTS[key]
    gg.clear_scene()
    objs = []

    if state is None:
        print(f"[game_harvest] variant={key}({v['label']}) COMPARE seed={seed}")
        # 相机在 +X 侧：+X 物体在画面左 → full 放 +0.34（左），depleted 放右
        _, _, _, o1 = build_one(key, "full", seed, xoff=0.34)
        _, _, _, o2 = build_one(key, "depleted", seed + 1000, xoff=-0.34)
        objs = o1 + o2
    else:
        print(f"[game_harvest] variant={key}({v['label']}) state={state} seed={seed}")
        _, _, _, objs = build_one(key, state, seed)

    maxz, span, n_vert = measure_all(objs)
    print(f"[game_harvest] verts={n_vert} h={maxz:.2f}m span={span:.2f}m")

    ground_objs = []
    if render_path:
        ground_objs = add_ground_disc(max(span * 0.9, 1.2) + 5.0)
        setup_camera_lights(maxz, span)
        gg.render_preview(render_path)
        print(f"[game_harvest] rendered {render_path}")

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "ground" in obj.name.lower():
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)),
                    exist_ok=True)
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[game_harvest] exported {export_path}")

    print(f"[game_harvest] done in {time.time() - t0:.1f}s")
    return dict(variant=key, state=state, h=round(maxz, 2),
                span=round(span, 2), verts=n_vert)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed = 1
    variant = None
    state = None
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
                print(f"[game_harvest] unknown --variant {variant!r}; "
                      f"legal variants = {sorted(VARIANTS)}", file=sys.stderr)
                raise SystemExit(64)
            i += 2
        elif arg == "--state" and i + 1 < len(argv):
            state = argv[i + 1]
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
    if state is not None and state not in ("full", "depleted"):
        # 原实现是 state = None 静默回落成默认状态；与 --variant 守卫同一类缺陷，改为硬失败
        print(f"[game_harvest] unknown --state {state!r}; "
              f"legal states = ['depleted', 'full']", file=sys.stderr)
        raise SystemExit(64)

    if do_all:
        keys = list(VARIANTS.keys())
        if variant and variant in VARIANTS:
            keys = [variant]
        results = []
        for k, key in enumerate(keys):
            results.append(run_plant(
                key, seed + k * 101, state=None,
                render_path=os.path.join(outdir, f"harvest_{key}.png")))
        print("\n[game_harvest] ===== 批量结果（对比模式） =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<8} "
                  f"h={r['h']}m span={r['span']}m verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "berry"
        run_plant(variant, seed, state=state,
                  render_path=render_path, export_path=export_path)


if __name__ == "__main__":
    main()
