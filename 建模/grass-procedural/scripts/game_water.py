"""水面植物生成器 — 异世界风 · 饥荒描边风 · 纯 bpy 管线。

湖岸 / 湖面装饰：芦苇丛（岸边）+ 睡莲（浮叶开花）+ 浮萍（纯贴水面）。
水面即 z=0 平面，茎叶基部下沉到水下被遮挡。5 个资产：

    reeds_green  苍翠芦苇丛     reeds_dry  枯黄芦苇丛
    lily_blossom 绯花睡莲       lily_glow  蓝月光莲
    duckweed     浮萍叶群

运行
====
    blender --background --factory-startup --python game_water.py -- --all [--seed 1]
    blender --background --factory-startup --python game_water.py -- --variant lily_glow 7 --export out.glb
"""

import copy
import importlib.util
import math
import os
import random
import sys
import time

import bpy

# ---- 共享设施：草管线 + 灌木几何（leaf_geo2 / stem_geo / 花珠点缀）
_HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location(
    "game_grass", os.path.join(_HERE, "game_grass.py"))
gg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gg)
_spec2 = importlib.util.spec_from_file_location(
    "game_shrub", os.path.join(_HERE, "game_shrub.py"))
gs = importlib.util.module_from_spec(_spec2)
_spec2.loader.exec_module(gs)

# ================================================================ 基础参数

BASE_PARAMS = dict(
    reed_n=(8, 10),           # 芦苇根数（叶鞘+弯折后单秆更贵，略减根数）
    reed_tiers=(5, 9),        # 每丛高度档数（"高低参差"直接来自档位）
    reed_h=(0.80, 1.62),      # 芦苇秆高档位区间
    reed_leaf=(0.25, 0.48),   # 苇叶长
    reed_sheath=(1, 2),       # 每秆叶鞘数（节处一圈短叶）
    lily_n=(6, 8),            # 睡莲浮叶数
    lily_r=(0.11, 0.20),      # 浮叶半径
    lily_gap=(0.85, 1.25),    # 浮叶 V 形缺口张角（rad）
    lily_veins=(8, 8),        # 放射叶脉条数（脊/谷交替）
    lily_flower=1.4,          # 开花概率（每叶）
    duck_n=(36, 54),          # 浮萍片数上限（兼容旧参数，实际按团簇算）
    duck_clusters=(5, 7),     # 浮萍团簇数
    duck_per_cluster=(4, 6),  # 每团杯状/心形片数（片小、团紧 → 连成一片）
    duck_r=(0.034, 0.062),    # 浮萍片半径
    spread=0.36,              # 簇散布半径
    sink=0.14,                # 水下下沉深度
    color_noise_amp=0.13,
    color_noise_scale=9.0,
    color_jitter=0.08,
    blade2_p=0.22,
    outline_blade=0.0032,     # 苇叶 / 浮萍描边（细叶）
    outline_stem=0.0026,      # 秆 / 柄描边
    outline_head=0.0045,      # 穗 / 花描边
)
















VARIANTS = dict(
    reeds_green=dict(label="苍翠芦苇", src="verdant", kind="reeds",
                     stem=(0.30, 0.32, 0.16), head=(0.38, 0.35, 0.18)),
    reeds_dry=dict(label="枯黄芦苇", src="ember", kind="reeds",
                   stem=(0.45, 0.37, 0.16), head=(0.68, 0.58, 0.34),
                   fluff=0.72),                 # 絮色提亮（干枯絮穗）
    lily_blossom=dict(label="绯花睡莲", src="blossom", kind="lily",
                      flower=True),
    lily_glow=dict(label="蓝月光莲", src="glowmoon", kind="lily",
                   flower=True, glow=True),
    duckweed=dict(label="浮萍", src="verdant", kind="duckweed"),
)

# ================================================================ 芦苇

# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.075, 0.115)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.05, r_node * 1.30], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, tilt, a, knee, nod):
    """5 节点秆中线：基部立直 → 中段折角 → 梢部回弯下垂。"""
    ca, sa = math.cos(a), math.sin(a)
    prof = (0.0,
            tilt * 0.30,
            tilt * 0.30 + knee * 0.55,
            tilt * 0.30 + knee,
            tilt * 0.30 + knee + nod * 0.45)
    zs = (0.0, 0.30, 0.60, 0.84, 1.0 - 0.055 * max(0.0, nod))
    return [(base[0] + ca * prof[i] * h,
             base[1] + sa * prof[i] * h,
             base[2] + zs[i] * h) for i in range(5)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


# ---------------------------------------------------------------- 局部几何

def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-9:
        return (0.0, 0.0, 1.0)
    return (v[0] / l, v[1] / l, v[2] / l)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _tube(pts, radii, sides=4, caps=True):
    """沿折线、逐点半径的圆管（端盖可选）；绕序朝外，同 game_harvest.tube_geo。"""
    n = len(pts)
    frames = []
    for i in range(n):
        if i == 0:
            t = _sub(pts[1], pts[0])
        elif i == n - 1:
            t = _sub(pts[-1], pts[-2])
        else:
            t = _sub(pts[i + 1], pts[i - 1])
        t = _norm(t)
        ref = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
        nrm = _norm(_cross(t, ref))
        bnr = _norm(_cross(t, nrm))
        frames.append((nrm, bnr))
    verts, faces = [], []
    for i, pt in enumerate(pts):
        nrm, bnr = frames[i]
        r = radii[i]
        for j in range(sides):
            ang = 2.0 * math.pi * j / sides
            ca, sa = math.cos(ang) * r, math.sin(ang) * r
            verts.append((pt[0] + nrm[0] * ca + bnr[0] * sa,
                          pt[1] + nrm[1] * ca + bnr[1] * sa,
                          pt[2] + nrm[2] * ca + bnr[2] * sa))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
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


def _axis_blob(verts, faces, origin, axis, r_xy, r_z):
    """把单位球压成沿 axis 的长椭球并落到 origin（芦苇穗）。"""
    ax = _norm(axis)
    ref = (0.0, 0.0, 1.0) if abs(ax[2]) < 0.95 else (1.0, 0.0, 0.0)
    u = _norm(_cross(ref, ax))
    v = _cross(ax, u)
    out = []
    for pt in verts:
        a, b, c = pt[0] * r_xy, pt[1] * r_xy, pt[2] * r_z
        out.append((origin[0] + u[0] * a + v[0] * b + ax[0] * c,
                    origin[1] + u[1] * a + v[1] * b + ax[1] * c,
                    origin[2] + u[2] * a + v[2] * b + ax[2] * c))
    return out, faces


def _vcol(verts, rng, p):
    """顶点色（倍数色）统一夹到 [0,1]：修掉枯黄芦苇 >1 的越界色（实测 1.0149）。"""
    cols = gg.blade_colors(verts, rng, p)
    if cols is None:
        return None
    out = []
    for c in cols:
        out.append((min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
                    min(1.0, max(0.0, c[2])), 1.0))
    return out


# ---------------------------------------------------------------- 芦苇

def _sheath(mesh, mats, rng, p, node, seg, a, r_node, h, colors):
    """叶鞘：贴秆的一圈短箍（下宽上窄）+ 节处 2 片外翻短叶。"""
    L = h * rng.uniform(0.085, 0.125)
    top = (node[0] + seg[0] * L, node[1] + seg[1] * L, node[2] + seg[2] * L)
    mesh.add(mats["stem"], *_tube([node, top],
                                  [r_node * 2.45, r_node * 1.35], sides=3))
    for kb in range(2):
        l = rng.uniform(0.075, 0.145) * (h / 1.2) ** 0.5
        v0, f0 = gs.leaf_geo2(l, l * 0.17, l * 0.26, l * 0.26)
        v0 = gg.transform_points(v0, rng.uniform(0.80, 1.20),
                                 a + 1.5 + kb * 2.5 + rng.uniform(-0.25, 0.25))
        v0 = [(v[0] + top[0], v[1] + top[1], v[2] + top[2]) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))


def _reed_axis(base, h, ang, a, env, kink):
    """6 节点秆中线：连续圆弧式弯折（梢部更弯）+ 一处膝折。"""
    ca, sa = math.cos(a), math.sin(a)
    t = (0.0, 0.22, 0.44, 0.65, 0.84, 1.0)
    lat = [h * math.tan(ang) * (x ** env) for x in t]
    lat[3] += kink * h
    zs = list(t)
    zs[-1] = 1.0 - 0.02 * env
    return [(base[0] + ca * lat[i], base[1] + sa * lat[i],
             base[2] + zs[i] * h) for i in range(6)]


def add_reed(rng, mats, mesh, p, base, colors, tier_h=None):
    """一根芦苇：6 节点弧弯秆 + 1~2 处叶鞘 + 外挂下垂穗 + 垂叶。"""
    h = tier_h if tier_h else rng.uniform(*p["reed_h"])
    a = rng.uniform(0.0, 6.283)
    ang = rng.uniform(0.05, 0.30)          # 整体外倾角（3°~17°）
    env = rng.uniform(1.15, 2.50)          # 弯折"靠上"程度：>1 = 梢部更弯
    kink = rng.uniform(0.004, 0.030)       # 一处膝折（读成被压过又回弹）
    pts = _reed_axis(base, h, ang, a, env, kink)
    rr = rng.uniform(0.90, 1.10)
    radii = [r * rr for r in (0.0115, 0.0108, 0.0098, 0.0082, 0.0062, 0.0046)]
    mesh.add(mats["stem"], *_tube(pts, radii, sides=4, caps=False))

    # 叶鞘：节处一圈短叶（芦苇识别结构，旧版完全没有）
    for idx in rng.sample((1, 2, 3, 4), rng.randint(*p.get("reed_sheath", (1, 2)))):
        seg = _norm(_sub(pts[idx + 1], pts[idx - 1]))
        _sheath(mesh, mats, rng, p, pts[idx], seg, a, radii[idx], h, colors)

    # 穗：短柄外挑 + 沿下垂轴挂长椭球（旧版是直插秆顶的竖直椭球）
    if rng.random() < 0.55:
        d = _norm(_sub(pts[5], pts[4]))
        hang = _norm((d[0] + math.cos(a) * 0.45, d[1] + math.sin(a) * 0.45,
                      d[2] - 1.10))
        hl = rng.uniform(0.070, 0.130)
        s = rng.uniform(0.010, 0.016)
        ped = (pts[5][0] + d[0] * hl * 0.14, pts[5][1] + d[1] * hl * 0.14,
               pts[5][2] + d[2] * hl * 0.14)
        mid = (ped[0] + hang[0] * hl * 0.30, ped[1] + hang[1] * hl * 0.30,
               ped[2] + hang[2] * hl * 0.30)
        mesh.add(mats["stem"], *_tube([pts[5], mid],
                                      [radii[5] * 0.85, 0.0034],
                                      sides=3, caps=False))
        cv = (mid[0] + hang[0] * hl * 0.48, mid[1] + hang[1] * hl * 0.48,
              mid[2] + hang[2] * hl * 0.48)
        v0, f0 = gg.sphere_geo(lat=3, lon=4)
        mesh.add(mats["head"], *_axis_blob(v0, f0, cv, hang, s, hl * 0.52))

    # 垂叶：2~3 片细长叶从中上部斜出下垂
    for _ in range(rng.randint(1, 2)):
        t = rng.uniform(0.25, 0.75)
        la = a + rng.uniform(-1.3, 1.3)
        px = pts[0][0] + (pts[5][0] - pts[0][0]) * t
        py = pts[0][1] + (pts[5][1] - pts[0][1]) * t
        pz = pts[0][2] + (pts[5][2] - pts[0][2]) * t
        l = rng.uniform(*p["reed_leaf"])
        v0, f0 = gs.leaf_geo2(l, l * rng.uniform(0.10, 0.15),
                              l * 0.10, l * 0.10)
        v0 = gg.transform_points(v0, rng.uniform(0.7, 1.20), la)
        v0 = [(v[0] + px, v[1] + py, v[2] + pz) for v in v0]
        mesh.add(colors(rng, mats), v0, f0, colors=_vcol(v0, rng, p))

def build_reeds(rng, mats, mesh, p, cfg):
    """芦苇丛：5~9 档高差（高秆居中、矮秆外缘）+ 基部聚拢的簇。"""
    def pick(rng, mats):
        roll = rng.random()
        if roll < 0.18:
            return mats["accent"]
        if roll < 0.18 + p["blade2_p"]:
            return mats["blade2"]
        return mats["blade"]

    n = rng.randint(*p["reed_n"])
    nt = rng.randint(*p.get("reed_tiers", (5, 9)))
    hmin, hmax = p["reed_h"]
    tiers = [hmin + (hmax - hmin) * (k / float(max(1, nt - 1))) ** 0.85
             for k in range(nt)]
    for _ in range(n):
        if rng.random() < 0.78:
            h = tiers[rng.randrange(nt)] * rng.uniform(0.96, 1.05)
        else:
            h = rng.uniform(hmin, hmax)
        nf = (h - hmin) / max(1e-6, hmax - hmin)
        a = rng.uniform(0.0, 6.283)
        d = (rng.uniform(0.0, 1.0) ** 0.7) * p["spread"] \
            * (1.0 - 0.42 * max(0.0, min(1.0, nf)))
        base = (math.cos(a) * d, math.sin(a) * d, -p["sink"] * 0.8)
        add_reed(rng, mats, mesh, p, base, pick, tier_h=h)

# ================================================================ 睡莲

def lily_pad(r, gap=1.05, veins=8):
    """睡莲浮叶：叶心 + 内环 + 外缘；V 形裂口（内窄外宽）+ 放射叶脉浮雕 + 边缘上翘。

    旧版是"中心落在轮缘上"的扇形平片（8 tris）——没有真正的 V 缺口、
    没有叶脉、没有厚度差，远看只剩一个圆盘。新版裂口张角随半径张开
    （内环 0.30×gap → 外缘 1.0×gap），外缘脊/谷顶点奇偶交替抬高
    ±(2.8~4.5) mm、半径 ±(3.8~6.2)%，读成放射叶脉 + 波状叶缘；
    裂口两侧叶瓣额外上卷。内环 8 点、外缘 16 点（2 个 quad + 1 tri /
    段）→ 每片 28 tris，比全 16+16 环省 38%。
    """
    nin = veins
    nout = veins * 2
    lift = 0.022
    verts = [(0.0, 0.0, -0.30 * lift)]
    for ring, cnt, fr, fg in ((0, nin, 0.46, 0.30), (1, nout, 1.0, 1.0)):
        g = gap * fg
        for k in range(cnt):
            ang = g * 0.5 + (2.0 * math.pi - g) * k / cnt
            z = lift * fr * fr
            if ring == 0:
                rr = r * fr
                z += 0.0008
            else:
                vein = (k % 2 == 0)
                rr = r * fr * (1.0 + (0.062 if vein else -0.038))
                z += (0.0045 if vein else -0.0028)
            d = min(ang, 2.0 * math.pi - ang)
            z += lift * 1.9 * max(0.0, 1.0 - d / (g * 1.5)) * fr
            verts.append((math.cos(ang) * rr, math.sin(ang) * rr, z))
    faces = []
    for k in range(nin - 1):                     # 叶心 → 内环
        faces.append((0, 1 + k, 2 + k))
    b = 1 + nin                                  # 外缘起点
    for k in range(nin - 1):                     # 内环 → 外缘（2 quad + 1 tri）
        faces.append((1 + k, b + 2 * k, b + 2 * k + 1, 2 + k))
        faces.append((2 + k, b + 2 * k + 1, b + 2 * k + 2))
    return verts, faces

def build_lily(rng, mats, mesh, p, cfg):
    """睡莲：V 形缺口 + 放射叶脉浮叶（三档浮水高度 + 微倾）+ 水下柄 + 花 / 光芯。"""
    def pick(rng, mats):
        roll = rng.random()
        if roll < 0.15 and "accent" in mats:   # glowmoon 源 accent_p=0 无此材质
            return mats["accent"]
        if roll < 0.15 + p["blade2_p"]:
            return mats["blade2"]
        return mats["blade"]

    n = rng.randint(*p["lily_n"])
    flowers = 0
    max_flowers = 1
    levels = (0.004, 0.017, 0.032)        # 三档浮水高度（旧版全在 0.015）
    vlo, vhi = p.get("lily_veins", (8, 10))
    veins = rng.choice([v for v in (8, 9, 10) if vlo <= v <= vhi] or [9])
    for _ in range(n):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.05, p["spread"])
        cx, cy = math.cos(a) * d, math.sin(a) * d
        r = rng.uniform(*p["lily_r"])
        az = rng.uniform(0.0, 6.283)
        z0 = levels[rng.randrange(3)] + rng.uniform(-0.002, 0.002)
        tx = rng.uniform(-0.075, 0.075)   # 叶面微倾（弧度）
        ty = rng.uniform(-0.075, 0.075)
        gap = rng.uniform(*p.get("lily_gap", (0.85, 1.25)))
        v0, f0 = lily_pad(r, gap=gap, veins=veins)
        v1 = []
        for v in v0:
            x = math.cos(az) * v[0] - math.sin(az) * v[1]
            y = math.sin(az) * v[0] + math.cos(az) * v[1]
            z = v[2] + x * math.sin(ty) + y * math.sin(tx)
            v1.append((x + cx, y + cy, z + z0))
        mesh.add(pick(rng, mats), v1, f0, colors=_vcol(v1, rng, p))
        # 水下短柄：从叶心垂到水底（顶端停在叶面以下，不穿出叶心）
        mesh.add(mats["stem"], *_tube([(cx, cy, -p["sink"]),
                                       (cx, cy, z0 - 0.012)],
                                      [0.006, 0.004], sides=3, caps=False))
        # 花 / 光芯：blossom 用五瓣花；glowmoon 用叶心光珠 + 环绕小珠
        if flowers < max_flowers and rng.random() < p["lily_flower"]:
            flowers += 1
            if "flower_p" in mats and cfg.get("flower") and \
                    not cfg.get("glow"):
                gg.add_flower(mesh, mats, (cx, cy, z0 + 0.020), rng,
                              scale=rng.uniform(2.0, 2.8))
            if cfg.get("glow"):
                gg.add_glow_bead(mesh, mats, (cx, cy, z0 + 0.007), rng,
                                 scale=rng.uniform(1.0, 1.25))
                for _ in range(2):
                    ba = rng.uniform(0.0, 6.283)
                    bd = r * rng.uniform(0.45, 0.75)
                    gg.add_glow_bead(
                        mesh, mats,
                        (cx + math.cos(ba) * bd, cy + math.sin(ba) * bd,
                         z0 - 0.002), rng, scale=rng.uniform(0.40, 0.60))

# ================================================================ 浮萍

def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 6
    gap = 0.62
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.36 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, base + k, base + k + 1, k + 1))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 6
    gap = 0.62
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.36 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, base + k, base + k + 1, k + 1))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 6
    gap = 0.62
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.36 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, base + k, base + k + 1, k + 1))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 6
    gap = 0.62
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.36 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 6
    gap = 0.62
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.36 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 6
    gap = 0.62
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.36 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 5
    gap = 0.66
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.36 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 5
    gap = 0.66
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.36 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 5
    gap = 0.66
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.36 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 5
    gap = 0.66
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.26 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 5
    gap = 0.66
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.26 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 5
    gap = 0.66
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.26 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——前缘裂口、边沿上卷、叶心微凹、带一圈薄裙边。"""
    seg = 5
    gap = 0.66
    rim, low = [], []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.08 * math.cos(3.0 * ang))
        rim.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.26 * r))
        rr2 = r * 0.88 * (1.0 + 0.08 * math.cos(3.0 * ang))
        low.append((math.cos(ang) * rr2, math.sin(ang) * rr2, 0.06 * r))
    verts = list(rim) + [(0.0, 0.0, -0.12 * r)] + low
    c = seg
    base = seg + 1
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    for k in range(seg - 1):
        faces.append((k, k + 1, base + k + 1, base + k))
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——6 点边沿上卷 + 叶心凹成碟 + 前缘缺口（V 口）。

    旧版是 4 tris 的平面扇形绿点；新版每片 6 tris 但有了"边沿-碟心"的
    高度差和前缘缺口，成簇后读成一片托着水面的小杯叶。
    """
    seg = 6
    gap = 0.66
    verts = []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.07 * math.cos(3.0 * ang))
        verts.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.30 * r))
    verts.append((0.0, 0.0, -0.34 * r))
    c = seg
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    return verts, faces


def duck_leaf(r, rng):
    """浮萍叶：微小杯状心形片——6 点边沿上卷 + 叶心凹成碟 + 前缘缺口（V 口）。

    旧版是 4 tris 的平面扇形绿点；新版每片 6 tris 但有了"边沿-碟心"的
    高度差和前缘缺口，成簇后读成一片托着水面的小杯叶。
    """
    seg = 6
    gap = 0.66
    verts = []
    for k in range(seg):
        ang = gap * 0.5 + (2.0 * math.pi - gap) * k / seg
        rr = r * (1.0 + 0.07 * math.cos(3.0 * ang))
        verts.append((math.cos(ang) * rr, math.sin(ang) * rr, 0.30 * r))
    verts.append((0.0, 0.0, -0.34 * r))
    c = seg
    faces = [(c, k, k + 1) for k in range(seg - 1)]
    return verts, faces


def build_duckweed(rng, mats, mesh, p, cfg):
    """浮萍：3~5 团成簇的微小杯状心形片（互相搭边）+ 少量散片 + 每团根须。"""
    def pick(rng, mats):
        roll = rng.random()
        if roll < 0.12:
            return mats["accent"]
        if roll < 0.12 + p["blade2_p"]:
            return mats["blade2"]
        return mats["blade"]

    def one_leaf(x, y):
        r = rng.uniform(*p.get("duck_r", (0.020, 0.038)))
        v0, f0 = duck_leaf(r, rng)
        az = rng.uniform(0.0, 6.283)
        ca, sa = math.cos(az), math.sin(az)
        z = 0.004 + rng.uniform(0.0, 0.006)
        v0 = [(v[0] * ca - v[1] * sa + x, v[0] * sa + v[1] * ca + y, v[2] + z)
              for v in v0]
        mesh.add(pick(rng, mats), v0, f0, colors=_vcol(v0, rng, p))

    def rootlet(x, y):
        # 浮萍根须：一根短丝垂到水下（成簇的识别细节）
        z0 = 0.004
        L = rng.uniform(0.030, 0.075)
        mesh.add(mats["stem"], *_tube([(x, y, z0 - 0.006),
                                       (x + rng.uniform(-0.004, 0.004),
                                        y + rng.uniform(-0.004, 0.004),
                                        z0 - L)],
                                      [0.0016, 0.0010], sides=3, caps=False))

    cl = rng.randint(*p.get("duck_clusters", (5, 7)))
    per = p.get("duck_per_cluster", (3, 4))
    for _ in range(cl):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.0, p["spread"] * 1.4)
        ccx, ccy = math.cos(a) * d, math.sin(a) * d
        for _ in range(rng.randint(*per)):
            la = rng.uniform(0.0, 6.283)
            ld = abs(rng.gauss(0.0, 0.045))
            one_leaf(ccx + math.cos(la) * ld, ccy + math.sin(la) * ld)
        rootlet(ccx + rng.uniform(-0.02, 0.02), ccy + rng.uniform(-0.02, 0.02))
    # 散片：零散漂浮的杯状片
    for _ in range(rng.randint(4, 6)):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.0, p["spread"] * 1.8)
        one_leaf(math.cos(a) * d, math.sin(a) * d)

# ================================================================ 材质

def build_materials(cfg):
    mats = gg.build_materials(gg.VARIANTS[cfg["src"]])
    if cfg["kind"] == "reeds":
        mats["stem"] = gg.make_mat("GC_ReedStem", cfg["stem"], 0.90)
        mats["head"] = gg.make_mat("GC_ReedHead", cfg["head"], 0.88)
    else:                       # 睡莲水下柄 / 浮萍备用
        mats["stem"] = gg.make_mat("GC_ReedStem", (0.30, 0.30, 0.16), 0.90)
    if cfg.get("glow"):
        # 大面积高强发光在日光预览下必然洗白成纯白（项目教训）：
        # 强度硬上限 1.0，保住青蓝光色不再过曝
        bsdf = mats["glow"].node_tree.nodes.get("Principled BSDF")
        bsdf.inputs["Emission Strength"].default_value = 1.0
    return mats


# ================================================================ 主流程

def build_water(seed, variant_key, render_path=None, export_path=None):
    cfg = VARIANTS[variant_key]
    p = copy.deepcopy(BASE_PARAMS)
    src = gg.VARIANTS[cfg["src"]]
    p["accent_p"] = src.get("accent_p", 0.0)

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[game_water] variant={variant_key}({cfg['label']}) seed={seed}")

    gg.clear_scene()
    mats = build_materials(cfg)
    mesh = gg.MeshBatch()

    if cfg["kind"] == "reeds":
        build_reeds(rng, mats, mesh, p, cfg)
    elif cfg["kind"] == "lily":
        build_lily(rng, mats, mesh, p, cfg)
    else:
        build_duckweed(rng, mats, mesh, p, cfg)

    # 反壳描边
    for obj in mesh.flush():
        name = obj.data.materials[0].name if obj.data.materials else ""
        if name in ("GC_Blade", "GC_Blade2", "GC_Accent"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_blade"])
        elif name in ("GC_ReedStem",):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_stem"])
        elif name in ("GC_ReedHead", "GC_FlowerP", "GC_FlowerC", "GC_Glow"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_head"])

    # 量尺寸
    maxz = 0.0
    n_vert = 0
    minx = miny = 1e9
    maxx = maxy = -1e9
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or "GC_Ground" in obj.name:
            continue
        n_vert += len(obj.data.vertices)
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x); maxx = max(maxx, co.x)
            miny = min(miny, co.y); maxy = max(maxy, co.y)
            maxz = max(maxz, co.z)
    span = max(maxx - minx, maxy - miny)
    print(f"[game_water] verts={n_vert} size: h={maxz:.2f}m span={span:.2f}m")

    if render_path:
        gg.add_ground(mats, mesh, max(span * 0.9, 1.0) + 2.0)
        ground_objs = [o for o in mesh.flush() if "GC_Ground" in o.name]
        gg.setup_camera_lights(max(maxz, 0.30), span)
        sun = bpy.data.objects.get("GC_Sun")
        if sun:
            sun.data.energy = 2.8
        fill = bpy.data.objects.get("GC_Fill")
        if fill:
            fill.data.energy = 0.9
        sc = bpy.context.scene
        try:
            sc.view_settings.look = "AgX - Medium High Contrast"
        except Exception:
            pass
        sc.view_settings.exposure = -0.2
        gg.render_preview(render_path, res=(640, 560))
        print(f"[game_water] rendered {render_path}")
        for obj in ground_objs:
            bpy.data.objects.remove(obj, do_unlink=True)

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "GC_Ground" in obj.name:
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)),
                    exist_ok=True)
        gg.flatten_vcol_for_export()
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[game_water] exported {export_path}")

    print(f"[game_water] done in {time.time() - t0:.1f}s")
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
                print(f"[game_water] unknown --variant {variant!r}; "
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
            results.append(build_water(
                seed + k * 101, key,
                render_path=os.path.join(outdir, f"water_{key}.png")))
        print("\n[game_water] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<6} "
                  f"seed={r['seed']:<5} h={r['h']}m span={r['span']}m "
                  f"verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "reeds_green"
        build_water(seed, variant, render_path=render_path,
                    export_path=export_path)


if __name__ == "__main__":
    main()
