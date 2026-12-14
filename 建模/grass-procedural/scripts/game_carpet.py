# -*- coding: utf-8 -*-
"""落叶 / 花瓣 / 苔藓地毯生成器 —— 三层结构版（v2, 2026-10-18）

几何分三层（全部由固定 seed 产出）：
  ① 不规则径向马赛克基底（~160 tri）
       · S=30~36 个扇区，外环随机留 2~4 个缺口扇区（断口，不做整圆）
       · 中心共享顶点扇形 + 中/外环逐瓦片独立 4 顶点：逐瓦片 z 微差 + 2% 内收
         → 清晰的马赛克刻面与"灰缝"，瓦片在 材质A/材质B 之间随机分配
       · 外缘半径 ±6% 锯齿；整体透镜高度场 lens_height()：
         中心 +0.045 浅丘 → 0.66R 起线性下沉到 -0.030 埋入土中
         （宽足迹落在 28° 坡地上时，外圈自带下沉量，减少半埋/半悬）
  ② 5~8 簇 × 4~6 片带厚度的折叶（20~28 tri/片）
       · 菱形截面 [左缘 / 中脊上 / 右缘 / 中脊下] 沿叶长放样 → 有厚度、边缘薄
       · 中脊相对叶缘抬起 = 叶脉起脊；cup 控制对折深度
  ③ 6~10 片点缀（碎花瓣 / 浆果珠 / 晶砂 / 花杯）

颜色（去荧光）：
  · 全件只有 1~2 个材质（GC_CarpetA / GC_CarpetB），全部无 emission；
    不再调用 game_grass.build_materials()（它会带 emissive 的 glow/crystal）。
  · 顶点色在生成器内逐点 clamp 到 [0,1]；导出前再走一遍 clamp_vcol_for_export()
    显式钳制烘焙后的 COLOR_0（UNORM 存储下 >1 会变白斑）。
  · 夜光变体（glowmoon / amethyst）改为"高明度 + 低饱和"顶点色，不用自发光。
  · 不再生成任何 *_Outline 描边图元。

用法：
    blender -b --factory-startup --python-exit-code 1 --python game_carpet.py -- \
        --variant petals_blossom --seed 101 --export D:/.../petals_blossom.glb
"""

import copy
import importlib.util
import math
import os
import random
import sys
import time

import bpy
from mathutils import Vector

_HERE = os.path.dirname(os.path.abspath(__file__))


def _load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


gg = _load(os.path.join(_HERE, "game_grass.py"), "game_grass")
gs = _load(os.path.join(_HERE, "game_shrub.py"), "game_shrub")


# ================================================================ 参数

BASE_PARAMS = dict(
    # ① 马赛克基底
    base_sectors=(30, 36),
    base_gap=(2, 4),          # 缺口扇区数（外环）
    base_r=1.22,              # 名义半径 → 外接 2.44 m（锯齿后 2.30~2.58）
    base_jag=0.06,            # 外缘半径抖动比例
    base_dome=0.045,          # 中心浅丘高度
    base_sink=0.030,          # 外缘下沉深度（埋入土中）
    base_ring=(0.34, 0.66),   # 两圈径向分割比例
    tile_shrink=0.02,         # 逐瓦片内收（灰缝）
    tile_dz=0.007,            # 逐瓦片抬降抖动
    tile_jitter=0.15,         # 逐瓦片明度抖动（上限比例）
    tile_hue=0.05,            # 逐瓦片色相抖动
    base_b_ratio=0.34,        # 瓦片分到 材质B 的比例
    ao_edge=0.80,             # 最外环顶点色压暗（假 AO）
    # ② 带厚度折叶
    cluster_n=(5, 8),
    cluster_pull=0.72,        # 簇心半径范围（× R）
    cluster_spread=0.26,      # 簇内散布半径（× R）
    leaf_per_cluster=(4, 6),
    leaf_tri_budget=620,
    leaf_l=(0.13, 0.22),      # 叶长 m
    leaf_w=(0.55, 0.75),      # 半叶宽 / 叶长
    leaf_ridge=(0.030, 0.058),  # 中脊抬起 / 叶长
    leaf_thick=(0.0016, 0.0028),  # 中脊厚度（绝对）
    leaf_lift=(0.004, 0.022),   # 离地抬升
    leaf_pitch=(0.03, 0.40),    # 叶柄端抬起（弧度）
    leaf_roll=0.35,             # 绕自身长轴歪斜
    leaf_arch=(0.06, 0.14),     # 叶身弧起 / 叶长
    leaf_curl=(0.08, 0.20),     # 叶尖下垂 / 叶长
    leaf_cup=(0.28, 0.34),      # 左右缘相对中脊的下垂
    leaf_stations=4,            # 3 → 20 tri，4 → 28 tri
    leaf_jitter=0.16,           # 逐叶明度抖动
    leaf_loose=0.22,            # 游离散叶比例（打破簇感）
    # ③ 点缀
    accent_n=(6, 10),
    accent_kinds=("chip",),
    accent_scale=(0.05, 0.10),
    accent_lift=(0.004, 0.020),
    accent_scale_ratio=(0.55, 1.0),   # 单件点缀尺寸略小于瓦片
    twig_n=(0, 0),
    # 通用
    color_jitter=0.10,
    color_noise_amp=0.10,
    color_noise_scale=6.0,
    age_desat=(0.06, 0.26),
    age_bright=(0.82, 1.00),   # 乘子上限必须 ≤1.0
)

VARIANTS = {
    # ------------------------------------------------ 落花瓣
    "petals_blossom": dict(
        label="绯樱花瓣毯", kind="petal", src="blossom",
        col_a=(0.60, 0.26, 0.34), col_b=(0.84, 0.52, 0.56),
        leaf_l=(0.10, 0.17), leaf_w=(0.74, 0.96),
        leaf_tri_budget=600, cluster_n=(6, 8), leaf_per_cluster=(5, 7),
        leaf_pitch=(0.02, 0.28), leaf_cup=(0.34, 0.42),
        accent_n=(6, 9), accent_kinds=("chip", "chip", "cup"),
        accent_scale=(0.06, 0.10), age_desat=(0.06, 0.24),
    ),
    # ------------------------------------------------ 落叶（焰秋）
    "leaves_ember": dict(
        label="焰秋落叶毯", kind="leaf", src="ember",
        col_a=(0.50, 0.21, 0.07), col_b=(0.76, 0.47, 0.13),
        leaf_l=(0.13, 0.21), leaf_w=(0.52, 0.72),
        leaf_tri_budget=640, twig_n=(3, 4),
        accent_kinds=("chip",), accent_scale=(0.06, 0.11),
        accent_n=(6, 9), age_desat=(0.08, 0.30),
    ),
    # ------------------------------------------------ 月光落瓣（夜光变体）
    "petals_glowmoon": dict(
        label="蓝月光瓣毯", kind="petal", src="glowmoon",
        col_a=(0.34, 0.46, 0.54), col_b=(0.62, 0.75, 0.79),
        leaf_l=(0.10, 0.17), leaf_w=(0.76, 0.98),
        leaf_tri_budget=580, cluster_n=(6, 8), leaf_per_cluster=(4, 6),
        leaf_pitch=(0.02, 0.26), leaf_cup=(0.34, 0.42),
        accent_n=(7, 10), accent_kinds=("bead", "chip", "chip"),
        accent_scale=(0.05, 0.09), age_desat=(0.06, 0.22),
    ),
    # ------------------------------------------------ 落叶（苍翠）
    "leaves_verdant": dict(
        label="苍翠落叶毯", kind="leaf", src="verdant",
        col_a=(0.24, 0.34, 0.13), col_b=(0.46, 0.52, 0.20),
        leaf_l=(0.14, 0.23), leaf_w=(0.55, 0.75),
        leaf_tri_budget=640,
        accent_n=(6, 9), accent_kinds=("chip",), accent_scale=(0.07, 0.12),
        age_desat=(0.08, 0.28),
    ),
    # ------------------------------------------------ 苔藓地被（夜光变体）
    "moss_amethyst": dict(
        label="紫晶苔毯", kind="moss", src="amethyst",
        col_a=(0.22, 0.28, 0.17), col_b=(0.42, 0.38, 0.52),
        leaf_l=(0.09, 0.15), leaf_w=(0.62, 0.84),
        leaf_tri_budget=560, cluster_n=(7, 9), leaf_per_cluster=(5, 7),
        leaf_pitch=(0.04, 0.34), leaf_cup=(0.30, 0.40),
        accent_n=(7, 10), accent_kinds=("shard", "chip"),
        accent_scale=(0.05, 0.09), tile_jitter=0.18,
        age_desat=(0.06, 0.24),
    ),
}


def P(variant_key):
    """BASE_PARAMS 打底 + 变体覆盖。"""
    p = copy.deepcopy(BASE_PARAMS)
    cfg = VARIANTS[variant_key]
    for k, v in cfg.items():
        if k in p:
            p[k] = v
    return p, cfg


# ================================================================ 小工具

def _clamp01(c):
    return (min(1.0, max(0.0, c[0])), min(1.0, max(0.0, c[1])),
            min(1.0, max(0.0, c[2])), 1.0)


def _mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def lens_height(x, y, p):
    """透镜形基底高度场：中心浅丘 → 外缘下沉。

    与马赛克顶点使用同一函数，保证叶片/点缀都坐在基底表面上。
    """
    R = p["base_r"]
    dome, sink = p["base_dome"], p["base_sink"]
    rr = math.hypot(x, y) / R
    inner = p["base_ring"][1]
    crown = dome * (1.0 - 0.42 * inner * inner)
    if rr <= inner:
        return dome * (1.0 - 0.42 * rr * rr)
    t = min(1.0, (rr - inner) / (1.0 - inner))
    return crown * (1.0 - t) + (-sink) * t


def _tint(rng, p, xyz, lum=1.0, desat=0.0, tint=(1.0, 1.0, 1.0)):
    """顶点色乘子：明度抖动 + 可选去饱和 + fBm 亮度噪声，输出已 clamp 到 [0,1]。"""
    j = p["color_jitter"]
    l = lum * rng.uniform(1.0 - j, 1.0 + j * 0.5)
    r, g, b = tint[0] * l, tint[1] * l, tint[2] * l
    if desat > 0.0:
        y = 0.299 * r + 0.587 * g + 0.114 * b
        r += (y - r) * desat
        g += (y - g) * desat
        b += (y - b) * desat
    nv = 1.0 + p["color_noise_amp"] * gg.noise.noise_vector(
        Vector(xyz) * p["color_noise_scale"]).x
    return _clamp01((r * nv, g * nv, b * nv, 1.0))


# ================================================================ ① 马赛克基底

def _grid_pts(rng, p, S):
    """两圈内部网格角点（环 0 / 环 1）：逐角方位与半径抖动。"""
    R = p["base_r"]
    step = 2.0 * math.pi / S
    grid = []
    for k, rf in enumerate(p["base_ring"]):
        row = []
        for i in range(S):
            a = step * i + rng.uniform(-0.18, 0.18) * step
            rr = R * rf * (1.0 + rng.uniform(-0.05, 0.05))
            x, y = math.cos(a) * rr, math.sin(a) * rr
            row.append((x, y, lens_height(x, y, p) + rng.uniform(-0.010, 0.010)))
        grid.append(row)
    return grid


def _outer_pts(rng, p, S):
    """外缘角点：更强半径锯齿 + 下沉（lens_height 已含 -base_sink）。"""
    R = p["base_r"]
    step = 2.0 * math.pi / S
    row = []
    for i in range(S):
        a = step * i + rng.uniform(-0.20, 0.20) * step
        jag = p["base_jag"]
        rr = R * (1.0 + rng.uniform(-jag, jag))
        x, y = math.cos(a) * rr, math.sin(a) * rr
        row.append((x, y, lens_height(x, y, p) + rng.uniform(-0.018, 0.014)))
    return row


def _shrink_quad(quad, t):
    """把四边形四角朝质心收缩 t 比例 → 形成灰缝。"""
    cx = sum(v[0] for v in quad) / 4.0
    cy = sum(v[1] for v in quad) / 4.0
    out = []
    for (x, y, z) in quad:
        out.append((cx + (x - cx) * (1.0 - t), cy + (y - cy) * (1.0 - t), z))
    return out


def mosaic_base_geo(rng, p, mesh, mats):
    """逐瓦片产出马赛克基底，直接写入 MeshBatch。返回 (tri, 瓦片统计)。"""
    S = rng.randint(*p["base_sectors"])
    n_gap = rng.randint(*p["base_gap"])
    gap = set(rng.sample(range(S), n_gap))
    grid = _grid_pts(rng, p, S)
    outer = _outer_pts(rng, p, S)
    step = 2.0 * math.pi / S

    def tile_tint(x, y, z, ao):
        """逐瓦片明度/色相扰动（乘子，≤1）。"""
        t = rng.uniform(1.0 - p["tile_jitter"], 1.0) * ao
        h = rng.uniform(-p["tile_hue"], p["tile_hue"])
        return _tint(rng, p, (x, y, z), lum=t,
                     desat=rng.uniform(0.0, p["age_desat"][1] * 0.6),
                     tint=(1.0 + h, 1.0 + rng.uniform(-0.03, 0.03), 1.0 - h))

    tri = 0
    n_a = n_b = 0

    # ---- 中心扇形：共享顶点，保证中心无缝
    apex = (0.0, 0.0, lens_height(0.0, 0.0, p))
    f_verts = [apex]
    f_faces = []
    f_cols = [_tint(rng, p, apex, lum=0.98, desat=0.10)]
    r0 = grid[0]
    for i in range(S):
        j = (i + 1) % S
        f_verts.append(r0[i])
        f_verts.append(r0[j])
        f_cols.append(tile_tint(r0[i][0], r0[i][1], r0[i][2], 1.0))
        f_cols.append(tile_tint(r0[j][0], r0[j][1], r0[j][2], 1.0))
        f_faces.append((0, len(f_verts) - 2, len(f_verts) - 1))
    mesh.add(mats["carpet_a"], f_verts, f_faces, colors=f_cols)
    tri += len(f_faces)
    n_a += 1

    # ---- 中环 / 外环：逐瓦片独立 4 顶点（z 微差 + 内收 → 马赛克刻面与灰缝）
    for k in range(2):
        ring_a = grid[k]
        ring_b = grid[k + 1] if k == 0 else outer
        ao = 0.92 if k == 0 else p["ao_edge"]
        for i in range(S):
            j = (i + 1) % S
            if k == 1 and i in gap:
                continue
            quad = [ring_a[i], ring_b[i], ring_b[j], ring_a[j]]
            dz = rng.uniform(-p["tile_dz"], p["tile_dz"]) * (1.0 + k)
            quad = [(x, y, z + dz) for (x, y, z) in _shrink_quad(quad, p["tile_shrink"])]
            cx = sum(v[0] for v in quad) / 4.0
            cy = sum(v[1] for v in quad) / 4.0
            cz = sum(v[2] for v in quad) / 4.0
            cols = [tile_tint(x, y, z, ao) for (x, y, z) in quad]
            m = "carpet_b" if rng.random() < p["base_b_ratio"] else "carpet_a"
            mesh.add(mats[m], quad, [(0, 1, 2, 3)], colors=cols)
            tri += 2
            if m == "carpet_b":
                n_b += 1
            else:
                n_a += 1
    return tri, S, n_gap, n_a, n_b


# ================================================================ ② 带厚度折叶

# 每站 (半宽系数, 中脊系数)
_LEAF_SHAPE = {
    3: ((0.52, 0.36), (1.00, 1.00), (0.22, 0.14)),
    4: ((0.46, 0.30), (1.00, 1.00), (0.86, 0.80), (0.18, 0.12)),
}


def thick_leaf_geo(rng, l, w, ridge, thick, stations=4, arch=0.10, curl=0.14,
                   cup=0.30, lift=0.0):
    """带厚度的折叶：菱形截面（左缘 / 中脊上 / 右缘 / 中脊下）沿叶长放样。

    截面 4 点 → 4 条纵向棱 × (stations-1) 段 × 2 tri + 两端封口 2×2 tri：
        stations=4 → 28 tri；stations=3 → 20 tri。
    cup>0 时左右缘低于中脊（对折），中脊相对叶缘抬起 = 叶脉起脊。
    法线朝外已经过叉积验算：侧面四边形为 (P_i@k, P_i@k+1, P_{i+1}@k+1, P_{i+1}@k)。
    """
    shp = _LEAF_SHAPE[stations]
    cup = cup * 0.6 + 0.2
    verts = []
    for si, (wf, rf) in enumerate(shp):
        t = si / float(stations - 1)
        x = l * t
        hw = max(0.004, w * 0.5 * wf)
        hr = max(0.0012, ridge * rf)
        zc = arch * math.sin(math.pi * (0.15 + 0.85 * t)) - curl * t * t
        ze = zc - hr * cup
        base = lift * (1.0 - t) ** 1.5
        verts.append((x, -hw, ze + base))             # 左缘
        verts.append((x, 0.0, zc + hr + base))        # 中脊上
        verts.append((x, hw, ze + base))              # 右缘
        verts.append((x, 0.0, zc + hr - thick + base))  # 中脊下
    faces = []
    seg = stations - 1
    for i in range(4):
        i2 = (i + 1) % 4
        for k in range(seg):
            faces.append((i * stations + k, i * stations + k + 1,
                          i2 * stations + k + 1, i2 * stations + k))
    faces.append((0, 1, 2, 3))                                    # 叶柄端（-X）
    o = (stations - 1) * 1
    faces.append((3 + o, 2 + o, 1 + o, 0 + o))                    # 叶尖端（+X）
    return verts, faces


def _leaf_cols(rng, p, verts, lum, under=0.82):
    """逐叶渐变（叶柄暗、叶尖亮）+ 叶背压暗 + fBm 噪声。"""
    cols = []
    n = len(verts)
    for i, (x, y, z) in enumerate(verts):
        t = (i // 4) / float(max(1, n // 4 - 1))
        base = (0.84 + 0.20 * t) * lum
        if i % 4 == 2:             # 右缘（底面侧）略暗，让折叶棱线读得出来
            base *= 0.92
        if i % 4 == 3:             # 中脊下（叶背）
            base *= under
        cols.append(_tint(rng, p, (x, y, z), lum=base,
                          desat=rng.uniform(*p["age_desat"]) * 0.5))
    return cols


def build_leaves(rng, p, cfg, mesh, mats, budget):
    """分簇散布带厚度折叶，返回 (实际 tri, 片数)。"""
    R = p["base_r"]
    nclus = rng.randint(*p["cluster_n"])
    clusters = []
    for _ in range(nclus):
        a = rng.uniform(0.0, 2.0 * math.pi)
        rr = R * p["cluster_pull"] * math.sqrt(rng.uniform(0.05, 1.0))
        clusters.append((math.cos(a) * rr, math.sin(a) * rr))

    spent, n_leaf = 0, 0
    stations = p["leaf_stations"]
    cost = 8 * (stations - 1) + 4
    spread = p["cluster_spread"] * R

    while spent < budget and n_leaf < 240:
        loose = rng.random() < p["leaf_loose"]
        if loose:
            a = rng.uniform(0.0, 2.0 * math.pi)
            rr = R * 0.94 * math.sqrt(rng.uniform(0.0, 1.0))
            x, y = math.cos(a) * rr, math.sin(a) * rr
        else:
            cx, cy = clusters[rng.randrange(len(clusters))]
            x = cx + rng.gauss(0.0, spread * 0.55)
            y = cy + rng.gauss(0.0, spread * 0.55)
            rr = math.hypot(x, y)
            if rr > R * 0.94:
                s = R * 0.94 / rr
                x, y = x * s, y * s
        st = rng.choice((stations, stations, max(3, stations - 1)))
        c = 8 * (st - 1) + 4
        if spent + c > budget and not loose:
            break
        if spent + c > budget:
            break
        l = rng.uniform(*p["leaf_l"])
        w = l * rng.uniform(*p["leaf_w"])
        verts, faces = thick_leaf_geo(
            rng, l, w,
            l * rng.uniform(*p["leaf_ridge"]),
            rng.uniform(*p["leaf_thick"]), stations=st,
            arch=l * rng.uniform(*p["leaf_arch"]),
            curl=l * rng.uniform(*p["leaf_curl"]),
            cup=rng.uniform(*p["leaf_cup"]),
            lift=rng.uniform(*p["leaf_lift"]))
        # 叶柄端抬起（pitch）+ 绕长轴歪斜（roll）+ 方位（yaw）
        verts = gg.transform_points(verts, rng.uniform(*p["leaf_pitch"]),
                                    rng.uniform(0.0, 360.0))
        tk = rng.uniform(-p["leaf_roll"], p["leaf_roll"])
        ct, stt = math.cos(tk), math.sin(tk)
        verts = [(vx, vy * ct - vz * stt, vy * stt + vz * ct) for (vx, vy, vz) in verts]
        z0 = lens_height(x, y, p) + 0.002
        verts = [(vx + x, vy + y, vz + z0) for (vx, vy, vz) in verts]
        lum = rng.uniform(*p["age_bright"])
        cols = _leaf_cols(rng, p, verts, lum)
        m = "carpet_b" if rng.random() < p["base_b_ratio"] else "carpet_a"
        mesh.add(mats[m], verts, faces, colors=cols)
        spent += c
        n_leaf += 1
    return spent, n_leaf


# ================================================================ ③ 点缀

def chip_geo(rng, sx, sy, h):
    """碎屑楔体（花瓣碎片 / 枯叶碎片）：上下三角面 + 3 侧面 = 8 tri，有厚度。"""
    pts = [(0.0, 0.0),
           (sx, rng.uniform(-0.35, 0.15) * sy),
           (rng.uniform(0.20, 0.55) * sx, sy)]
    top = [(px, py, h * 0.5) for (px, py) in pts]
    bot = [(px, py, -h * 0.5) for (px, py) in pts]
    verts = top + bot
    faces = [(0, 1, 2), (5, 4, 3),
             (0, 3, 4, 1), (1, 4, 5, 2), (2, 5, 3, 0)]
    return verts, faces


def flower_cup_geo(rng, r, h, seg=5):
    """花杯（上开口五棱锥台）：侧面 2·seg + 内壁 seg = 3·seg tri。"""
    verts = []
    for i in range(seg):
        a = 2.0 * math.pi * i / seg
        verts.append((math.cos(a) * r, 0.0, h))
    for i in range(seg):
        a = 2.0 * math.pi * i / seg
        rr = r * 0.42
        verts.append((math.cos(a) * rr, 0.0, h * 0.10))
    verts.append((0.0, 0.0, -h * 0.30))          # 杯底
    bot = 2 * seg
    fo, fi = [], []
    for i in range(seg):
        j = (i + 1) % seg
        fo.append((i, j, seg + j, seg + i))
        fi.append((seg + i, seg + j, bot))
    return verts, fo, fi, seg


def build_accents(rng, p, cfg, mesh, mats):
    """点缀层：碎片 / 晶砂 / 浆果珠 / 花杯。返回 (tri, 件数)。"""
    R = p["base_r"]
    kinds = p["accent_kinds"]
    n = rng.randint(*p["accent_n"])
    tri, cnt = 0, 0
    for _ in range(n):
        kind = kinds[rng.randrange(len(kinds))]
        a = rng.uniform(0.0, 2.0 * math.pi)
        rr = R * 0.92 * math.sqrt(rng.uniform(0.02, 1.0))
        x, y = math.cos(a) * rr, math.sin(a) * rr
        z0 = lens_height(x, y, p)
        s = rng.uniform(*p["accent_scale"])
        lift = rng.uniform(*p["accent_lift"])
        if kind == "cup":
            verts, fo, fi, seg = flower_cup_geo(rng, s * 0.55, s * 0.9)
            verts = [(vx * 0.92, vy + s * 0.10, vz) for (vx, vy, vz) in verts]
            fo = [tuple(reversed(f)) for f in fo]
            verts = gg.transform_points(verts, rng.uniform(0.10, 0.55),
                                        rng.uniform(0.0, 360.0))
            faces = fo + fi
            cti = 3 * seg
        elif kind == "bead":
            verts, faces = gg.octa_geo()
            k = rng.uniform(0.9, 1.8)
            verts = [(vx * s * 0.5, vy * s * 0.5, vz * s * 0.5 * k) for (vx, vy, vz) in verts]
            cti = 8
        elif kind == "shard":
            verts, faces = gg.octa_geo()
            k = rng.uniform(1.6, 2.8)
            verts = [(vx * s * 0.35, vy * s * 0.35, vz * s * 0.5 * k) for (vx, vy, vz) in verts]
            verts = gg.transform_points(verts, rng.uniform(-0.45, 0.45),
                                        rng.uniform(0.0, 360.0))
            cti = 8
        else:  # chip
            verts, faces = chip_geo(rng, s * rng.uniform(*p["accent_scale_ratio"]),
                                    s * rng.uniform(*p["accent_scale_ratio"]),
                                    s * rng.uniform(0.16, 0.30))
            verts = gg.transform_points(verts, rng.uniform(-0.30, 0.30),
                                        rng.uniform(0.0, 360.0))
            cti = 8
        verts = [(vx + x, vy + y, vz + z0 + lift) for (vx, vy, vz) in verts]
        lum = rng.uniform(0.62, 1.0) if kind != "bead" else rng.uniform(0.86, 1.0)
        cols = [_tint(rng, p, (vx, vy, vz), lum=lum * 1.0,
                      desat=rng.uniform(0.0, 0.35)) for (vx, vy, vz) in verts]
        m = "carpet_b" if (kind != "chip" or rng.random() < 0.6) else "carpet_a"
        mesh.add(mats[m], verts, faces, colors=cols)
        tri += cti
        cnt += 1
    return tri, cnt


def build_twigs(rng, p, cfg, mesh, mats):
    """枯枝（焰秋落叶毯专用）：细锥柱，暗顶点色。返回 tri。"""
    n = rng.randint(*p["twig_n"])
    if n <= 0:
        return 0
    R = p["base_r"]
    _v = {"verts": [], "faces": []}
    tri = 0
    for _ in range(n):
        a = rng.uniform(0.0, 2.0 * math.pi)
        rr = R * 0.80 * math.sqrt(rng.uniform(0.05, 1.0))
        x, y = math.cos(a) * rr, math.sin(a) * rr
        z0 = lens_height(x, y, p)
        ln = rng.uniform(0.20, 0.34)
        ang = rng.uniform(0.0, 2.0 * math.pi)
        bend = rng.uniform(0.06, 0.16)
        pts = []
        for i in range(3):
            t = i / 2.0
            pts.append((x + math.cos(ang) * ln * t,
                        y + math.sin(ang) * ln * t,
                        z0 + 0.012 + bend * math.sin(math.pi * t)))
        v, f = gs.stem_geo(pts, rng.uniform(0.010, 0.014), rng.uniform(0.004, 0.006), sides=4)
        cols = [_tint(rng, p, (vx, vy, vz), lum=rng.uniform(0.30, 0.46), desat=0.15)
                for (vx, vy, vz) in v]
        mesh.add(mats["carpet_a"], v, f, colors=cols)
        tri += sum(1 if len(fc) == 3 else 2 for fc in f)
    return tri


# ================================================================ 材质

def build_materials(cfg):
    """只建 2 个材质，全部无 emission（夜光靠高明度低饱和顶点色）。"""
    a = gg.make_mat("GC_CarpetA", cfg["col_a"], rough=0.92)
    b = gg.make_mat("GC_CarpetB", cfg["col_b"], rough=0.90)
    gg._add_vcol_mul(a)
    gg._add_vcol_mul(b)
    return {"carpet_a": a, "carpet_b": b}


# ================================================================ 组装

def build_carpet(rng, mats, mesh, p, cfg):
    stats = {}
    t0 = time.time()
    tri_base, S, n_gap, na, nb = mosaic_base_geo(rng, p, mesh, mats)
    stats["base"] = tri_base
    stats["sectors"] = S
    stats["gap_sectors"] = n_gap
    stats["base_tiles_a"] = na
    stats["base_tiles_b"] = nb
    print(f"[game_carpet] base: {tri_base} tri  S={S} gaps={n_gap} tiles A/B={na}/{nb} "
          f"({time.time() - t0:.1f}s)")

    t0 = time.time()
    tri_leaf, n_leaf = build_leaves(rng, p, cfg, mesh, mats, p["leaf_tri_budget"])
    stats["leaf"] = tri_leaf
    stats["leaf_n"] = n_leaf
    print(f"[game_carpet] leaves: {tri_leaf} tri / {n_leaf} 片 ({time.time() - t0:.1f}s)")

    t0 = time.time()
    tri_acc, n_acc = build_accents(rng, p, cfg, mesh, mats)
    tri_twig = build_twigs(rng, p, cfg, mesh, mats)
    stats["accent"] = tri_acc + tri_twig
    stats["accent_n"] = n_acc
    print(f"[game_carpet] accents: {tri_acc + tri_twig} tri / {n_acc} 件 "
          f"(twigs {tri_twig}) ({time.time() - t0:.1f}s)")

    mesh.flush()
    stats["total"] = tri_base + tri_leaf + tri_acc + tri_twig
    print(f"[game_carpet] TOTAL {stats['total']} tri")
    return stats


def clamp_vcol_for_export():
    """导出前显式把 COLOR_0 钳到 [0,1]。

    UNORM 存储下 >1 会被钳成 1.0 → 白斑烘进资产（历史荧光根因之一）。
    """
    n = 0
    hi = 0.0
    for me in bpy.data.meshes:
        ca = me.color_attributes.get("Col")
        if ca is None:
            continue
        for d in ca.data:
            c = d.color
            m = max(c[0], c[1], c[2])
            if m > hi:
                hi = m
            if m > 1.0 or min(c[0], c[1], c[2]) < 0.0:
                d.color = _clamp01(c)
                n += 1
    print(f"[game_carpet] clamp_vcol_for_export: 原最大 {hi:.4f} → 已钳制 {n} 个顶点色")
    return hi, n


def _bbox(objs):
    mn = [1e9, 1e9, 1e9]
    mx = [-1e9, -1e9, -1e9]
    for o in objs:
        if o.type != "MESH":
            continue
        for v in o.data.vertices:
            w = o.matrix_world @ v.co
            for i in range(3):
                mn[i] = min(mn[i], w[i])
                mx[i] = max(mx[i], w[i])
    return mn, mx


def build_carpet_asset(seed=1, variant_key="petals_blossom", render_path=None,
                       export_path=None):
    cfg = VARIANTS[variant_key]
    p, cfg = P(variant_key)
    rng = random.Random(seed)
    mesh = gg.MeshBatch()

    stats = build_carpet(rng, build_materials(cfg), mesh, p, cfg)

    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    mn, mx = _bbox(objs)
    span = (mx[0] - mn[0], mx[1] - mn[1], mx[2] - mn[2])
    print(f"[game_carpet] {variant_key}: {stats['total']} tri / {len(objs)} 图元 | "
          f"外接 {span[0]:.2f} x {span[1]:.2f} x {span[2]:.2f} m | "
          f"z [{mn[2]:.3f}, {mx[2]:.3f}]")
    assert stats["total"] <= 1600, f"三角数失控: {stats['total']}"

    if export_path:
        # 导出前清掉场景里的相机/灯光/地面（gitignored 资产严格只有网格）
        for o in list(bpy.data.objects):
            if o.type in ("CAMERA", "LIGHT"):
                bpy.data.objects.remove(o, do_unlink=True)
        for o in list(bpy.data.objects):
            if o.type == "MESH" and o.name.startswith(("Ground", "Preview")):
                bpy.data.objects.remove(o, do_unlink=True)
        gg.flatten_vcol_for_export()
        clamp_vcol_for_export()
        os.makedirs(os.path.dirname(export_path), exist_ok=True)
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            use_selection=False, export_apply=True,
            export_yup=True, export_normals=True,
            export_texcoords=False, export_materials="EXPORT")
        print(f"[game_carpet] exported -> {export_path}")

    if render_path:
        gg.setup_camera_lights(mn[2], max(span))
        cam = bpy.data.objects.get("PreviewCam")
        if cam:
            a = math.radians(-90.0)
            el = math.radians(14.0)
            dist = max(max(span), 0.8) * 1.45 + 0.30
            cam.location = (math.cos(a) * math.cos(el) * dist,
                            math.sin(a) * math.cos(el) * dist,
                            mn[2] + 0.35 + math.sin(el) * dist)
            cam.rotation_euler = (math.radians(90.0 - 14.0), 0.0, a + math.pi / 2.0)
        gg.render_preview(render_path)
    return stats


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    variant, seed, render_path, export_path, outdir, do_all = None, 1, None, None, None, False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--variant" and i + 1 < len(argv):
            variant = argv[i + 1]; i += 2
        elif a == "--render" and i + 1 < len(argv):
            render_path = argv[i + 1]; i += 2
        elif a == "--export" and i + 1 < len(argv):
            export_path = argv[i + 1]; i += 2
        elif a == "--outdir" and i + 1 < len(argv):
            outdir = argv[i + 1]; i += 2
        elif a == "--seed" and i + 1 < len(argv):
            seed = int(argv[i + 1]); i += 2
        elif a == "--all":
            do_all = True; i += 1
        else:
            try:
                seed = int(a)
            except ValueError:
                pass
            i += 1

    if do_all:
        first_state = {}
        for k in VARIANTS:
            gg.clear_scene()
            rp = os.path.join(outdir, f"{k}.png") if outdir else None
            st = build_carpet_asset(seed, k, render_path=rp, export_path=None)
            first_state[k] = st["total"]
        print(f"[game_carpet] --all 三角数: {first_state}")
        return

    if variant is None or variant not in VARIANTS:
        print(f"[game_carpet] 需要 --variant，可选: {sorted(VARIANTS)}", file=sys.stderr)
        sys.exit(1)
    gg.clear_scene()
    build_carpet_asset(seed, variant, render_path=render_path, export_path=export_path)


if __name__ == "__main__":
    main()