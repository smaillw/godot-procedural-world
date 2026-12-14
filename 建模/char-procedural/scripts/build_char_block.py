# -*- coding: utf-8 -*-
"""build_char_block.py — 方块可爱版四变体（实验件，不碰正式 8 件）

四变体（每个：人 + 坐骑 + 草食 + 肉食），全部留在方块 / 正交语言里：
  v1  纯正交方块：零倒角、严格轴向对齐，最接近 Minecraft 原生
  v2  圆角软方块：大倒角磨圆 12 条棱，仍是方块结构
  v3  方块 Q 版：头更大、身更短、手脚更粗，结构仍是方块
  v4  方块动物组：MC 骨架（长条身 + 四根方柱腿 + 方块头）+ MC 玩家模型人形

只写 lab_block / lab_block_sil / lab_block_color，正式 assets/char_cute/*.glb 不动。

用法：
  blender --background --factory-startup --python-exit-code 1 \
    --python build_char_block.py -- [--only v1] [--no-color] [--no-render]
"""
import math
import os
import random
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
QUAD_DIR = os.path.normpath(os.path.join(HERE, "..", "..", "quad-procedural", "scripts"))
sys.path.insert(0, QUAD_DIR)
import quad_lib as Q  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


LAB_DIR = arg("--export", r"D:\游戏\建模\godot\assets\char_cute\lab_block")
SIL_DIR = arg("--sil", r"D:\游戏\_shots\char_cute\lab_block_sil")
SHOT_DIR = arg("--shots-out", r"D:\游戏\_shots\char_cute\lab_block_color")
SHOT_RAW = os.path.join(SHOT_DIR, "raw")
ONLY = [s.strip() for s in arg("--only", "").split(",") if s.strip()]
NO_RENDER = "--no-render" in ARGS
NO_COLOR = "--no-color" in ARGS
for d in (LAB_DIR, SIL_DIR, SHOT_DIR, SHOT_RAW):
    os.makedirs(d, exist_ok=True)


def sh(c, k):
    return tuple(min(1.0, x * k) for x in c)


# 色板：四变体共用，比较的是形体不是配色
C_SKIN = Q.hexc("#C08A63")
C_HAIR = Q.hexc("#4A3728")
C_CLOTH = Q.hexc("#3E4C5C")      # 内裤
C_FUR = Q.hexc("#78746E")
C_FUR_L = Q.hexc("#948D82")
C_FUR_D = Q.hexc("#5F5A53")
C_DARK = Q.hexc("#241D18")


# ══════════════════════════════════════════════════════════════════
# 方块几何：轴向立方 / 倒角立方 / 面片
# ══════════════════════════════════════════════════════════════════
def cube(b, x0, y0, z0, x1, y1, z1, col):
    """严格轴向立方体，六个面各自带一点明度梯度（平光下也能读出朝向）。"""
    P = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
         (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
    I = [b.v(*p) for p in P]
    b.quad(I[0], I[3], I[2], I[1], sh(col, 0.86))   # 背
    b.quad(I[4], I[5], I[6], I[7], sh(col, 1.04))   # 前
    b.quad(I[0], I[1], I[5], I[4], sh(col, 0.90))   # 底
    b.quad(I[3], I[7], I[6], I[2], sh(col, 1.10))   # 顶
    b.quad(I[0], I[4], I[7], I[3], sh(col, 0.96))   # 左
    b.quad(I[1], I[2], I[6], I[5], sh(col, 1.00))   # 右


def _sect(hx, hz, ch):
    """x-z 截面：ch=0 为四棱，ch>0 为八棱（切掉竖向棱）。"""
    if ch <= 1e-6:
        return [(hx, hz), (-hx, hz), (-hx, -hz), (hx, -hz)]
    ch = min(ch, hx * 0.9, hz * 0.9)
    return [(hx, hz - ch), (hx - ch, hz), (-hx + ch, hz), (-hx, hz - ch),
            (-hx, -hz + ch), (-hx + ch, -hz), (hx - ch, -hz), (hx, -hz + ch)]


def _cap(b, ring, col, flip):
    idx = list(range(len(ring)))
    while len(idx) > 4:
        q = idx[:4]
        if flip:
            b.quad(ring[q[3]], ring[q[2]], ring[q[1]], ring[q[0]], col)
        else:
            b.quad(ring[q[0]], ring[q[1]], ring[q[2]], ring[q[3]], col)
        idx = [idx[3]] + idx[4:] + [idx[0]]
    if flip:
        b.quad(ring[idx[3]], ring[idx[2]], ring[idx[1]], ring[idx[0]], col)
    else:
        b.quad(ring[idx[0]], ring[idx[1]], ring[idx[2]], ring[idx[3]], col)


def prism(b, rows, col, ch=0.0, top=None, bot=None):
    """rows = [(y, cx, cz, 半宽x, 半深z)]，按 y 向上扫。"""
    rings = []
    for (y, cx, cz, hx, hz) in rows:
        rings.append([b.v(cx + u, y, cz + w) for (u, w) in _sect(hx, hz, ch)])
    for i in range(len(rings) - 1):
        lo, hi = rings[i], rings[i + 1]
        for k in range(len(lo)):
            j = (k + 1) % len(lo)
            b.quad(lo[k], lo[j], hi[j], hi[k], col)
    _cap(b, rings[0], bot or sh(col, 0.88), True)
    _cap(b, rings[-1], top or sh(col, 1.10), False)


def rcube(b, x0, y0, z0, x1, y1, z1, ch, col):
    """12 条棱全倒角的方块：上下两端收截面 + 八棱中段。"""
    hx, hz = (x1 - x0) * 0.5, (z1 - z0) * 0.5
    cx, cz = (x0 + x1) * 0.5, (z0 + z1) * 0.5
    ch = min(ch, hx * 0.8, hz * 0.8, (y1 - y0) * 0.34)
    rows = [(y0, cx, cz, hx - ch, hz - ch),
            (y0 + ch, cx, cz, hx, hz),
            (y1 - ch, cx, cz, hx, hz),
            (y1, cx, cz, hx - ch, hz - ch)]
    prism(b, rows, col, ch=ch * 0.8,
          top=sh(col, 1.10), bot=sh(col, 0.88))


def putter(b, bevel):
    def put(c, s, col):
        x0, x1 = c[0] - s[0] * 0.5, c[0] + s[0] * 0.5
        y0, y1 = c[1] - s[1] * 0.5, c[1] + s[1] * 0.5
        z0, z1 = c[2] - s[2] * 0.5, c[2] + s[2] * 0.5
        if bevel <= 0.0:
            cube(b, x0, y0, z0, x1, y1, z1, col)
        else:
            rcube(b, x0, y0, z0, x1, y1, z1, bevel * min(s), col)
    return put


def faceplate(b, x, y, hx, hz, w, h, col):
    b.plate(x, y, hz, w, h, (0.0, 0.0, 1.0), col)


# ══════════════════════════════════════════════════════════════════
# 人形：同一套拓扑（头/发/颈/躯干/臂/手/腿/脚/内裤），只有尺寸和倒角不同
#   'arm' / 'leg' / 'hand' / 'foot' 的 x 是"半边中心"，左右镜像
# ══════════════════════════════════════════════════════════════════
HUMAN = {}

HUMAN["v1"] = dict(
    head=((0, 1.530, 0), (0.30, 0.30, 0.29)),
    hair_cap=((0, 1.705, -0.005), (0.32, 0.06, 0.31)),
    hair_back=((0, 1.600, -0.155), (0.32, 0.24, 0.06)),
    neck=((0, 1.375, 0), (0.10, 0.09, 0.10)),
    torso=((0, 1.115, 0), (0.34, 0.48, 0.19)),
    under=((0, 0.840, 0), (0.36, 0.18, 0.21)),
    arm=((0.215, 1.100, 0), (0.09, 0.47, 0.12)),
    hand=((0.215, 0.845, 0.005), (0.10, 0.10, 0.13)),
    leg=((0.095, 0.420, 0), (0.12, 0.84, 0.15)),
    foot=((0.095, 0.045, 0.030), (0.12, 0.09, 0.21)),
    eyes=(0.070, 1.560, 0.055, 0.070),
    mouth=(0.0, 1.445, 0.060, 0.022),
)

HUMAN["v2"] = HUMAN["v1"]

HUMAN["v3"] = dict(
    head=((0, 1.070, 0), (0.46, 0.42, 0.42)),
    hair_cap=((0, 1.305, -0.005), (0.48, 0.07, 0.44)),
    hair_back=((0, 1.150, -0.245), (0.48, 0.28, 0.07)),
    neck=((0, 0.845, 0), (0.14, 0.07, 0.14)),
    torso=((0, 0.670, 0), (0.36, 0.34, 0.24)),
    under=((0, 0.555, 0), (0.40, 0.15, 0.26)),
    arm=((0.255, 0.670, 0), (0.15, 0.34, 0.17)),
    hand=((0.255, 0.440, 0.005), (0.17, 0.15, 0.19)),
    leg=((0.105, 0.250, 0), (0.17, 0.50, 0.20)),
    foot=((0.105, 0.045, 0.030), (0.17, 0.09, 0.26)),
    eyes=(0.100, 1.100, 0.100, 0.110),
    mouth=(0.0, 0.965, 0.080, 0.030),
)

HUMAN["v4"] = dict(
    head=((0, 1.575, 0), (0.45, 0.45, 0.45)),
    hair_cap=((0, 1.830, 0), (0.47, 0.06, 0.47)),
    hair_back=((0, 1.680, -0.240), (0.45, 0.26, 0.06)),
    neck=None,
    torso=((0, 1.015, 0), (0.45, 0.68, 0.225)),
    under=((0, 0.745, 0), (0.47, 0.14, 0.245)),
    arm=((0.330, 1.015, 0), (0.225, 0.675, 0.225)),
    hand=None,
    leg=((0.118, 0.3375, 0), (0.226, 0.675, 0.225)),
    foot=((0.118, 0.035, 0.030), (0.23, 0.07, 0.30)),
    eyes=(0.1125, 1.600, 0.1125, 0.1125),
    mouth=(0.0, 1.470, 0.110, 0.035),
)


def human(b, key, put):
    D = HUMAN[key]
    put(D["torso"][0], D["torso"][1], C_SKIN)
    put(D["under"][0], D["under"][1], C_CLOTH)
    for s in (-1, 1):
        put((s * D["leg"][0][0], D["leg"][0][1], D["leg"][0][2]),
            D["leg"][1], sh(C_SKIN, 0.94))
        put((s * D["foot"][0][0], D["foot"][0][1], D["foot"][0][2]),
            D["foot"][1], sh(C_SKIN, 0.86))
        put((s * D["arm"][0][0], D["arm"][0][1], D["arm"][0][2]),
            D["arm"][1], sh(C_SKIN, 0.98))
        if D["hand"]:
            put((s * D["hand"][0][0], D["hand"][0][1], D["hand"][0][2]),
                D["hand"][1], sh(C_SKIN, 0.93))
    if D["neck"]:
        put(D["neck"][0], D["neck"][1], sh(C_SKIN, 0.90))
    put(D["head"][0], D["head"][1], C_SKIN)
    put(D["hair_cap"][0], D["hair_cap"][1], C_HAIR)
    put(D["hair_back"][0], D["hair_back"][1], C_HAIR)
    fz = D["head"][0][2] + D["head"][1][2] * 0.5 + 0.002
    ex, ey, ew, eh = D["eyes"]
    for s in (-1, 1):
        b.plate(s * ex, ey, fz, ew, eh, (0.0, 0.0, 1.0), C_DARK)
    b.plate(D["mouth"][0], D["mouth"][1], fz, D["mouth"][2], D["mouth"][3],
            (0.0, 0.0, 1.0), sh(C_DARK, 1.3))


# ══════════════════════════════════════════════════════════════════
# 三只动物：同一套拓扑（长条身 + 四柱腿 + 方块头 + 颈 + 吻 + 耳 + 尾）
# ══════════════════════════════════════════════════════════════════
MOUNT = {}
MOUNT["v1"] = dict(
    body=((0, 1.100, -0.05), (0.40, 0.36, 0.90)),
    leg_x=0.15, leg_z=(0.28, -0.34), leg_c=0.47, leg_s=(0.12, 0.94, 0.12),
    hoof_c=0.05, hoof_s=(0.14, 0.10, 0.15),
    neck=((0, 1.450, 0.30), (0.24, 0.36, 0.26)),
    head=((0, 1.660, 0.53), (0.26, 0.26, 0.42)),
    muzzle=((0, 1.600, 0.80), (0.20, 0.18, 0.14)),
    ear=((0, 1.845, 0.34), (0.06, 0.14, 0.06)), ear_x=0.075,
    mane=((0, 1.620, 0.18), (0.08, 0.34, 0.10)),
    tail=((0, 0.950, -0.53), (0.10, 0.36, 0.10)),
    eyes=(0.085, 1.710, 0.740, 0.050, 0.060),
    nostril=(0.050, 1.620, 0.872, 0.030, 0.030),
)
# V2 大倒角会让父件端面内收 6~9 cm，耳/尾必须更深地插进去才不断开
MOUNT["v2"] = dict(
    MOUNT["v1"],
    ear=((0, 1.800, 0.34), (0.06, 0.16, 0.06)),
    tail=((0, 0.950, -0.52), (0.10, 0.36, 0.10)),
)
MOUNT["v3"] = dict(
    body=((0, 0.950, -0.04), (0.46, 0.40, 0.78)),
    leg_x=0.17, leg_z=(0.25, -0.30), leg_c=0.39, leg_s=(0.16, 0.78, 0.16),
    hoof_c=0.05, hoof_s=(0.18, 0.10, 0.18),
    neck=((0, 1.220, 0.26), (0.28, 0.30, 0.28)),
    head=((0, 1.440, 0.50), (0.34, 0.34, 0.46)),
    muzzle=((0, 1.380, 0.75), (0.24, 0.22, 0.14)),
    ear=((0, 1.630, 0.36), (0.08, 0.16, 0.07)), ear_x=0.095,
    mane=((0, 1.400, 0.16), (0.10, 0.30, 0.12)),
    tail=((0, 0.800, -0.47), (0.12, 0.32, 0.12)),
    eyes=(0.110, 1.490, 0.732, 0.075, 0.085),
    nostril=(0.065, 1.390, 0.822, 0.040, 0.040),
)
MOUNT["v4"] = dict(
    body=((0, 1.050, -0.05), (0.46, 0.46, 1.05)),
    leg_x=0.16, leg_z=(0.34, -0.36), leg_c=0.42, leg_s=(0.16, 0.84, 0.16),
    hoof_c=0.05, hoof_s=(0.18, 0.10, 0.18),
    neck=((0, 1.440, 0.32), (0.32, 0.40, 0.32)),
    head=((0, 1.660, 0.58), (0.30, 0.30, 0.50)),
    muzzle=((0, 1.600, 0.88), (0.22, 0.20, 0.14)),
    ear=((0, 1.880, 0.40), (0.07, 0.16, 0.07)), ear_x=0.085,
    mane=((0, 1.620, 0.19), (0.10, 0.38, 0.12)),
    tail=((0, 0.900, -0.62), (0.12, 0.40, 0.12)),
    eyes=(0.100, 1.710, 0.832, 0.055, 0.065),
    nostril=(0.060, 1.610, 0.952, 0.035, 0.035),
)

HERB = {}
HERB["v1"] = dict(
    body=((0, 0.460, -0.02), (0.30, 0.30, 0.46)),
    leg_x=0.10, leg_z=(0.14, -0.16), leg_c=0.16, leg_s=(0.075, 0.32, 0.075),
    paw_c=0.025, paw_s=(0.085, 0.05, 0.13),
    head=((0, 0.660, 0.22), (0.28, 0.26, 0.26)),
    muzzle=((0, 0.585, 0.37), (0.16, 0.12, 0.10)),
    ear=((0, 0.915, 0.18), (0.06, 0.30, 0.05)), ear_x=0.080,
    tail=((0, 0.500, -0.27), (0.10, 0.10, 0.08)),
    eyes=(0.075, 0.700, 0.352, 0.045, 0.055),
    nostril=(0.0, 0.585, 0.422, 0.050, 0.035),
)
HERB["v2"] = dict(
    HERB["v1"],
    leg_c=0.20, leg_s=(0.075, 0.40, 0.075),
)
HERB["v3"] = dict(
    body=((0, 0.480, -0.02), (0.34, 0.34, 0.44)),
    leg_x=0.11, leg_z=(0.13, -0.15), leg_c=0.17, leg_s=(0.10, 0.34, 0.10),
    paw_c=0.025, paw_s=(0.11, 0.05, 0.15),
    head=((0, 0.680, 0.20), (0.36, 0.34, 0.32)),
    muzzle=((0, 0.600, 0.38), (0.20, 0.16, 0.10)),
    ear=((0, 0.965, 0.16), (0.09, 0.28, 0.06)), ear_x=0.105,
    tail=((0, 0.520, -0.26), (0.12, 0.12, 0.09)),
    eyes=(0.100, 0.730, 0.362, 0.065, 0.078),
    nostril=(0.0, 0.600, 0.432, 0.062, 0.045),
)
HERB["v4"] = dict(
    body=((0, 0.460, -0.02), (0.44, 0.40, 0.60)),
    leg_x=0.12, leg_z=(0.18, -0.18), leg_c=0.17, leg_s=(0.14, 0.34, 0.14),
    paw_c=0.025, paw_s=(0.15, 0.05, 0.16),
    head=((0, 0.720, 0.24), (0.40, 0.34, 0.34)),
    muzzle=((0, 0.660, 0.44), (0.26, 0.18, 0.14)),
    ear=((0, 1.030, 0.20), (0.11, 0.32, 0.07)), ear_x=0.115,
    tail=((0, 0.520, -0.34), (0.12, 0.12, 0.10)),
    eyes=(0.100, 0.760, 0.412, 0.060, 0.070),
    nostril=(0.0, 0.660, 0.512, 0.080, 0.050),
)

CARN = {}
CARN["v1"] = dict(
    body=((0, 0.400, -0.06), (0.28, 0.26, 0.52)),
    leg_x=0.10, leg_z=(0.16, -0.18), leg_c=0.14, leg_s=(0.07, 0.28, 0.07),
    paw_c=0.025, paw_s=(0.08, 0.05, 0.12),
    head=((0, 0.600, 0.24), (0.28, 0.24, 0.24)),
    muzzle=((0, 0.550, 0.42), (0.14, 0.12, 0.14)),
    ear=((0, 0.770, 0.20), (0.07, 0.14, 0.05)), ear_x=0.085,
    tail=((0, 0.560, -0.42), (0.10, 0.10, 0.28)),
    eyes=(0.075, 0.640, 0.362, 0.045, 0.055),
    nostril=(0.0, 0.550, 0.492, 0.040, 0.030),
)
CARN["v2"] = dict(
    CARN["v1"],
    leg_c=0.175, leg_s=(0.07, 0.35, 0.07),
    ear=((0, 0.760, 0.20), (0.07, 0.16, 0.05)),
    tail=((0, 0.500, -0.40), (0.10, 0.16, 0.28)),
)
CARN["v3"] = dict(
    body=((0, 0.400, -0.06), (0.34, 0.30, 0.50)),
    leg_x=0.12, leg_z=(0.15, -0.17), leg_c=0.15, leg_s=(0.09, 0.30, 0.09),
    paw_c=0.025, paw_s=(0.10, 0.05, 0.14),
    head=((0, 0.600, 0.22), (0.36, 0.30, 0.30)),
    muzzle=((0, 0.550, 0.41), (0.18, 0.14, 0.14)),
    ear=((0, 0.810, 0.18), (0.09, 0.14, 0.06)), ear_x=0.110,
    tail=((0, 0.560, -0.40), (0.12, 0.12, 0.26)),
    eyes=(0.090, 0.640, 0.372, 0.060, 0.072),
    nostril=(0.0, 0.550, 0.482, 0.050, 0.038),
)
CARN["v4"] = dict(
    body=((0, 0.420, -0.06), (0.38, 0.36, 0.66)),
    leg_x=0.12, leg_z=(0.20, -0.22), leg_c=0.14, leg_s=(0.13, 0.28, 0.13),
    paw_c=0.025, paw_s=(0.14, 0.05, 0.15),
    head=((0, 0.620, 0.24), (0.38, 0.34, 0.34)),
    muzzle=((0, 0.560, 0.47), (0.20, 0.16, 0.18)),
    ear=((0, 0.860, 0.22), (0.10, 0.16, 0.06)), ear_x=0.120,
    tail=((0, 0.580, -0.46), (0.12, 0.12, 0.30)),
    eyes=(0.100, 0.660, 0.412, 0.055, 0.065),
    nostril=(0.0, 0.560, 0.562, 0.050, 0.038),
)


def mount(b, key, put):
    D = MOUNT[key]
    fur, fur_l, fur_d = C_FUR, C_FUR_L, C_FUR_D
    put(D["body"][0], D["body"][1], fur)
    for s in (-1, 1):
        for zz in D["leg_z"]:
            put((s * D["leg_x"], D["leg_c"], zz), D["leg_s"], sh(fur, 0.93))
            put((s * D["leg_x"], D["hoof_c"], zz), D["hoof_s"], fur_d)
    put(D["neck"][0], D["neck"][1], sh(fur, 0.97))
    put(D["head"][0], D["head"][1], sh(fur, 1.04))
    put(D["muzzle"][0], D["muzzle"][1], fur_l)
    put(D["mane"][0], D["mane"][1], fur_d)
    put(D["tail"][0], D["tail"][1], fur_d)
    for s in (-1, 1):
        put((s * D["ear_x"], D["ear"][0][1], D["ear"][0][2]), D["ear"][1], fur_d)
    ex, ey, ez, ew, eh = D["eyes"]
    for s in (-1, 1):
        b.plate(s * ex, ey, ez, ew, eh, (0.0, 0.0, 1.0), C_DARK)
    nx, ny, nz, nw, nh = D["nostril"]
    for s in (-1, 1):
        b.plate(s * nx, ny, nz, nw, nh, (0.0, 0.0, 1.0), sh(fur_d, 0.6))


def herb(b, key, put):
    D = HERB[key]
    fur, fur_l, fur_d = C_FUR, C_FUR_L, C_FUR_D
    put(D["body"][0], D["body"][1], fur)
    for s in (-1, 1):
        for zz in D["leg_z"]:
            put((s * D["leg_x"], D["leg_c"], zz), D["leg_s"], sh(fur, 0.93))
            put((s * D["leg_x"], D["paw_c"], zz + 0.02), D["paw_s"], sh(fur, 0.86))
    put(D["head"][0], D["head"][1], sh(fur, 1.04))
    put(D["muzzle"][0], D["muzzle"][1], fur_l)
    put(D["tail"][0], D["tail"][1], fur_l)
    ec, es = D["ear"]
    for s in (-1, 1):
        put((s * D["ear_x"], ec[1], ec[2]), es, sh(fur, 0.95))
        b.plate(s * D["ear_x"], ec[1], ec[2] + es[2] * 0.5 + 0.002,
                es[0] * 0.55, es[1] * 0.72, (0.0, 0.0, 1.0), sh(fur_l, 1.02))
    ex, ey, ez, ew, eh = D["eyes"]
    for s in (-1, 1):
        b.plate(s * ex, ey, ez, ew, eh, (0.0, 0.0, 1.0), C_DARK)
    nx, ny, nz, nw, nh = D["nostril"]
    b.plate(nx, ny, nz, nw, nh, (0.0, 0.0, 1.0), sh(C_DARK, 1.4))


def carn(b, key, put):
    D = CARN[key]
    fur, fur_l, fur_d = C_FUR, C_FUR_L, C_FUR_D
    put(D["body"][0], D["body"][1], fur)
    for s in (-1, 1):
        for zz in D["leg_z"]:
            put((s * D["leg_x"], D["leg_c"], zz), D["leg_s"], sh(fur, 1.06))
            put((s * D["leg_x"], D["paw_c"], zz + 0.02), D["paw_s"], sh(fur, 1.14))
    put(D["head"][0], D["head"][1], sh(fur, 1.10))
    put(D["muzzle"][0], D["muzzle"][1], fur_l)
    put(D["tail"][0], D["tail"][1], fur_l)
    for s in (-1, 1):
        put((s * D["ear_x"], D["ear"][0][1], D["ear"][0][2]), D["ear"][1], fur_d)
    ex, ey, ez, ew, eh = D["eyes"]
    for s in (-1, 1):
        b.plate(s * ex, ey, ez, ew, eh, (0.0, 0.0, 1.0), C_DARK)
    nx, ny, nz, nw, nh = D["nostril"]
    b.plate(nx, ny, nz, nw, nh, (0.0, 0.0, 1.0), sh(C_DARK, 0.9))


SPECIES = ("human", "mount", "herb", "carn")
BEVEL = {"v1": 0.0, "v2": 0.24, "v3": 0.0, "v4": 0.0}
FN = {"human": human, "mount": mount, "herb": herb, "carn": carn}


def make(v, sp):
    b = Q.QB()
    put = putter(b, BEVEL[v])
    FN[sp](b, v, put)
    return b, "blk_%s_%s" % (v, sp)


BUILDERS = {"%s_%s" % (v, sp): (v, sp) for v in ("v1", "v2", "v3", "v4")
            for sp in SPECIES}


# ══════════════════════════════════════════════════════════════════
# 场景道具：平涂地面 + 草簇 + 石 + 树（同一套低模块面语言）
# ══════════════════════════════════════════════════════════════════
C_GROUND = Q.hexc("#7C9155")
C_GRASS = Q.hexc("#6C8A47")
C_GRASS_L = Q.hexc("#87A05C")
C_ROCK = Q.hexc("#8C8880")
C_ROCK_D = Q.hexc("#6F6B64")
C_BARK = Q.hexc("#6B5A45")
C_LEAF = Q.hexc("#5C7A44")
C_LEAF_L = Q.hexc("#6F8C50")


def build_props():
    out = []
    b = Q.QB()
    cube(b, -30, -0.10, -30, 30, 0.0, 30, C_GROUND)
    out.append(Q.build("prp_ground", b))

    b = Q.QB()
    rng = random.Random(7)
    for (x, z) in ((-0.9, 0.9), (0.8, 0.6), (1.5, -1.4), (-1.6, 1.6), (2.5, 2.2)):
        for i in range(6):
            hh = rng.uniform(0.22, 0.40)
            dx = rng.uniform(-0.12, 0.12)
            dz = rng.uniform(-0.10, 0.10)
            cube(b, x + dx - 0.018, 0.0, z + dz - 0.03,
                 x + dx + 0.018, hh, z + dz + 0.03,
                 C_GRASS if i % 2 else C_GRASS_L)
    out.append(Q.build("prp_grass", b))

    b = Q.QB()
    rng = random.Random(11)
    b.lump((2.1, 0.30, -0.20), 0.58, rng, res=2, squash=0.72, amp=0.30,
           col_top=C_ROCK, col_bot=C_ROCK_D)
    rng = random.Random(12)
    b.lump((3.1, 0.22, 1.20), 0.34, rng, res=2, squash=0.80, amp=0.30,
           col_top=C_ROCK, col_bot=C_ROCK_D)
    out.append(Q.build("prp_rock", b))

    b = Q.QB()
    tx, tz = -2.9, -0.9
    prism(b, [(0.0, tx, tz, 0.11, 0.11), (1.95, tx, tz, 0.075, 0.075)],
          C_BARK, 0.02, top=sh(C_BARK, 1.06))
    prism(b, [(1.95, tx, tz, 0.075, 0.075), (2.10, tx, tz, 0.05, 0.05)],
          sh(C_BARK, 0.95), 0.02)
    rng = random.Random(21)
    b.lump((tx - 0.05, 2.45, tz + 0.02), 0.95, rng, res=2, squash=0.72, amp=0.26,
           col_top=C_LEAF_L, col_bot=C_LEAF)
    rng = random.Random(22)
    b.lump((tx + 0.30, 3.05, tz - 0.10), 0.62, rng, res=2, squash=0.78, amp=0.26,
           col_top=C_LEAF_L, col_bot=C_LEAF)
    out.append(Q.build("prp_tree", b))
    return out


# ══════════════════════════════════════════════════════════════════
# 渲染
# ══════════════════════════════════════════════════════════════════
def bb(ob):
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for v in ob.data.vertices:
        w = ob.matrix_world @ v.co
        for i in range(3):
            mn[i] = min(mn[i], w[i])
            mx[i] = max(mx[i], w[i])
    return mn, mx


def M(x, y, z):
    """建模坐标（x 右 / y 上 / z 前）→ Blender 坐标。"""
    return (x, -z, y)


def sil_render(ob, name, height, span):
    sc = bpy.context.scene
    hidden = []
    for o in bpy.data.objects:
        if o.type == "MESH" and o is not ob and not o.hide_render:
            o.hide_render = True
            hidden.append(o)
    sc.render.engine = "BLENDER_EEVEE_NEXT"
    sc.render.resolution_x, sc.render.resolution_y = 640, 880
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = "PNG"
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.eevee.taa_render_samples = 8
    w = bpy.data.worlds.new("SilWorld")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (1, 1, 1, 1)
    bg.inputs[1].default_value = 1.0
    sil = bpy.data.materials.new("SilMat")
    sil.use_nodes = True
    nt = sil.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs[0].default_value = (0.0, 0.0, 0.0, 1.0)
    nt.links.new(em.outputs[0], out.inputs[0])
    ob.data.materials.clear()
    ob.data.materials.append(sil)
    cam = bpy.data.objects.new("SilCam", bpy.data.cameras.new("SilCam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = (span or height) * 1.22
    cz = height * 0.50
    views = {
        "front": ((0.0, -6.0, cz), (math.radians(90), 0.0, 0.0)),
        "side": ((6.0, 0.0, cz), (math.radians(90), 0.0, math.radians(90))),
    }
    for tag, (loc, rot) in views.items():
        cam.location = loc
        cam.rotation_euler = rot
        sc.render.filepath = os.path.join(SIL_DIR, "%s_%s.png" % (name, tag))
        bpy.ops.render.render(write_still=True)
    cam.location = (3.4, -3.9, height * 0.78)
    cam.rotation_euler = (Vector((0.0, 0.0, height * 0.46)) - cam.location
                          ).to_track_quat("-Z", "Y").to_euler()
    sc.render.filepath = os.path.join(SIL_DIR, "%s_34.png" % name)
    bpy.ops.render.render(write_still=True)
    sc.camera = None
    bpy.data.objects.remove(cam, do_unlink=True)
    for o in hidden:
        o.hide_render = False


def color_setup():
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE_NEXT"
    sc.render.resolution_x, sc.render.resolution_y = 1600, 1000
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.eevee.taa_render_samples = 8
    w = bpy.data.worlds.new("ColWorld")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.70, 0.76, 0.80, 1.0)
    bg.inputs[1].default_value = 0.62
    for nm, en, rot in (("SunKey", 2.3, (math.radians(50), 0, math.radians(34))),
                        ("SunFill", 0.55, (math.radians(62), 0, math.radians(-118)))):
        li = bpy.data.lights.new(nm, "SUN")
        li.energy = en
        li.angle = math.radians(7)
        ob = bpy.data.objects.new(nm, li)
        ob.rotation_euler = rot
        sc.collection.objects.link(ob)
    cam = bpy.data.objects.new("ShotCam", bpy.data.cameras.new("ShotCam"))
    sc.collection.objects.link(cam)
    cam.data.sensor_fit = "VERTICAL"
    cam.data.sensor_height = 24.0
    sc.camera = cam
    return cam


def aim(cam, pos_m, tgt_m, lens):
    cam.location = Vector(M(*pos_m))
    cam.data.lens = lens
    cam.rotation_euler = (Vector(M(*tgt_m)) - cam.location).to_track_quat(
        "-Z", "Y").to_euler()


def shot(cam, path, pos_m, tgt_m, lens):
    aim(cam, pos_m, tgt_m, lens)
    sc = bpy.context.scene
    sc.camera = cam
    sc.render.resolution_x, sc.render.resolution_y = 1600, 1000
    sc.render.film_transparent = False
    sc.render.image_settings.color_mode = "RGB"
    sc.world = bpy.data.worlds["ColWorld"]
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


def shot_masks(path, keep):
    """只留 keep 里的物体，透明底渲一张，用来取剪影 alpha。"""
    sc = bpy.context.scene
    hidden = []
    for o in bpy.data.objects:
        if o.type == "MESH" and o not in keep:
            o.hide_render = True
            hidden.append(o)
    sc.render.film_transparent = True
    sc.render.resolution_x, sc.render.resolution_y = 1600, 1000
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    sc.render.film_transparent = False
    sc.render.image_settings.color_mode = "RGB"
    for o in hidden:
        o.hide_render = False


def dress_objs(ob_bevel=0.0):
    """换装测试件：上衣比躯干每边外扩 15 mm，披风距背 5 mm。"""
    b = Q.QB()
    p = putter(b, ob_bevel)
    p((0, 1.150, 0), (0.37, 0.34, 0.22), Q.hexc("#D9CDB4"))       # 上衣
    p((0, 0.930, -0.115), (0.40, 0.86, 0.03), Q.hexc("#7E4B3A"))   # 披风
    return Q.build("dress", b)


def main():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    props = build_props()
    cam = color_setup()
    names = [n for n in BUILDERS if (not ONLY or n.split("_")[0] in ONLY)]
    for key in names:
        v, sp = BUILDERS[key]
        b, name = make(v, sp)
        b.weld(1e-5)
        bad = sum(1 for q in b.q if len(set(q[:4])) < 4)
        if bad:
            print("[blk] WARN %-16s %d degenerate" % (name, bad))
        ob = Q.build(name, b)
        n0 = len(ob.data.polygons)
        if ob.data.validate(verbose=False, clean_customdata=False):
            print("[blk] FIXED %-16s %d -> %d" % (name, n0, len(ob.data.polygons)))
        mn, mx = bb(ob)
        h = mx[2] - mn[2]
        w = mx[0] - mn[0]
        d = mx[1] - mn[1]
        Q.export_glb(os.path.join(LAB_DIR, name + ".glb"), [ob])
        print("[blk] %-16s tris=%4d verts=%4d h=%.3f w=%.3f d=%.3f y0=%.4f"
              % (name, len(ob.data.polygons) * 2, len(b.pos), h, w, d, mn[2]))
        if NO_RENDER:
            bpy.data.objects.remove(ob, do_unlink=True)
            continue
        if not NO_COLOR:
            for tag in ("near", "far", "scene"):
                if tag == "near":
                    dist = 2.0
                    cov = max(h * 1.45, 1.9)
                    pos, tgt = (0.62, h * 0.70, 1.85), (0.0, h * 0.48, 0.0)
                    lens = 24.0 * dist / cov
                elif tag == "far":
                    pos, tgt = (0.0, 1.55, 15.0), (0.0, h * 0.50, 0.0)
                    lens = 29.7
                else:
                    pos, tgt = (2.2, 1.9, 5.6), (0.0, h * 0.50, 0.0)
                    lens = 35.0
                p = os.path.join(SHOT_RAW, "%s_%s.png" % (name, tag))
                shot(cam, p, pos, tgt, lens)
                shot_masks(os.path.join(SHOT_RAW, "_m_%s_%s.png" % (name, tag)),
                           [ob])
                if tag == "scene":
                    shot_masks(os.path.join(SHOT_RAW, "_p_%s_%s.png" % (name, tag)),
                               props[1:])
            if sp == "human":
                dr = dress_objs(BEVEL[v])
                pos, tgt, lens = (1.15, 1.30, 2.25), (0.0, 0.95, 0.0), 30.0
                p = os.path.join(SHOT_RAW, "%s_dress.png" % name)
                shot(cam, p, pos, tgt, lens)
                shot_masks(os.path.join(SHOT_RAW, "_m_%s_dress.png" % name),
                           [ob, dr])
                bpy.data.objects.remove(dr, do_unlink=True)
        sil_render(ob, name, h, max(h, w * 1.375, d * 1.375))
        bpy.data.objects.remove(ob, do_unlink=True)
    print("[blk] done -> %s" % LAB_DIR)


main()

