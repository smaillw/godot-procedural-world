# -*- coding: utf-8 -*-
"""build_char_lab.py — 角色重设计实验：四套互不相同的设计语言（不碰正式 8 件）

四套语言（每套：人 + 坐骑 + 草食 + 肉食）：
  ds_*     A 饥荒剪影：细长四肢、头大身瘦、手脚夸张、姿态歪斜
  blob_*   B 团子黏土：全身圆润无缝、软体、没有直角
  paper_*  C 剪纸纸片：薄片几何 + 正面朝向，2.5D
  puppet_* D 布偶木偶：关节外露、缝线、拼接

只写 assets/char_cute/lab/，正式 assets/char_cute/*.glb 不动。
另出黑白剪影（正/侧/3-4）到 _shots/char_cute/lab_sil/。

用法：
  blender --background --factory-startup --python-exit-code 1 \
    --python build_char_lab.py -- [--no-render] [--only ds,blob]
"""
import math
import os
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


LAB_DIR = arg("--export", r"D:\游戏\建模\godot\assets\char_cute\lab")
SIL_DIR = arg("--sil", r"D:\游戏\_shots\char_cute\lab_sil")
ONLY = [s.strip() for s in arg("--only", "").split(",") if s.strip()]
NO_RENDER = "--no-render" in ARGS
os.makedirs(LAB_DIR, exist_ok=True)
os.makedirs(SIL_DIR, exist_ok=True)

_LIGHT = (-0.72, 0.22, -0.66)


def sh(c, k):
    return tuple(min(1.0, x * k) for x in c)


# ══════════════════════════════════════════════════════════════════
# 通用几何：八边倒角截面 / 竖直棱柱 / 圆管 / 球 / 平面轮廓挤出
# ══════════════════════════════════════════════════════════════════
def _sect(hd, hw, ch):
    if ch <= 1e-6:
        return [(hd, hw), (-hd, hw), (-hd, -hw), (hd, -hw)]
    ch = min(ch, hd * 0.9, hw * 0.9)
    return [(hd, hw - ch), (hd - ch, hw), (-hd + ch, hw), (-hd, hw - ch),
            (-hd, -hw + ch), (-hd + ch, -hw), (hd - ch, -hw), (hd, -hw + ch)]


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
    """rows = [(y, cx, cz, 半深, 半宽)]，倒角截面（ch=0 时退化成 4 棱），按 y 向上扫。"""
    rings = []
    for (y, cx, cz, hd, hw) in rows:
        rings.append([b.v(cx + u, y, cz + w) for (u, w) in _sect(hd, hw, ch)])
    for i in range(len(rings) - 1):
        lo, hi = rings[i], rings[i + 1]
        for k in range(len(lo)):
            j = (k + 1) % len(lo)
            b.quad(lo[k], lo[j], hi[j], hi[k], col)
    _cap(b, rings[0], bot or sh(col, 0.90), True)
    _cap(b, rings[-1], top or sh(col, 1.06), False)


def _dir(p):
    L = math.sqrt(p[0] ** 2 + p[1] ** 2 + p[2] ** 2) or 1e-9
    return (p[0] / L, p[1] / L, p[2] / L)


def _frames(pts, ref):
    n = len(pts)
    tan = []
    for i in range(n):
        if i == 0:
            d = [pts[1][k] - pts[0][k] for k in range(3)]
        elif i == n - 1:
            d = [pts[-1][k] - pts[-2][k] for k in range(3)]
        else:
            d = [pts[i + 1][k] - pts[i - 1][k] for k in range(3)]
        tan.append(_dir(d))
    out = []
    for t in tan:
        dot = t[0] * ref[0] + t[1] * ref[1] + t[2] * ref[2]
        u = [ref[k] - t[k] * dot for k in range(3)]
        if u[0] ** 2 + u[1] ** 2 + u[2] ** 2 < 1e-8:
            alt = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
            dot = t[0] * alt[0] + t[1] * alt[1] + t[2] * alt[2]
            u = [alt[k] - t[k] * dot for k in range(3)]
        u = _dir(u)
        v = (t[1] * u[2] - t[2] * u[1], t[2] * u[0] - t[0] * u[2],
             t[0] * u[1] - t[1] * u[0])
        out.append((u, v))
    return out


def tube(b, pts, radii, col, seg=6, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True,
         rot=0.0, top=None, bot=None):
    """沿折线扫 N 棱管；radii 为标量或 (ru, rv)。"""
    frames = _frames(pts, ref)
    rows = []
    for i, p in enumerate(pts):
        u, v = frames[i]
        r = radii[i]
        ru, rv = (r, r) if isinstance(r, (int, float)) else r
        row = []
        for k in range(seg):
            a = math.tau * k / seg + rot
            ca, sa = math.cos(a), math.sin(a)
            row.append(b.v(p[0] + u[0] * ca * ru + v[0] * sa * rv,
                           p[1] + u[1] * ca * ru + v[1] * sa * rv,
                           p[2] + u[2] * ca * ru + v[2] * sa * rv))
        rows.append(row)
    for i in range(len(rows) - 1):
        lo, hi = rows[i], rows[i + 1]
        u, v = frames[i]
        for k in range(seg):
            j = (k + 1) % seg
            a = math.tau * (k + 0.5) / seg + rot
            ca, sa = math.cos(a), math.sin(a)
            n = _dir((u[0] * ca + v[0] * sa, u[1] * ca + v[1] * sa,
                      u[2] * ca + v[2] * sa))
            c = col
            if top is not None and n[1] > 0.52:
                c = top
            elif bot is not None and n[1] < -0.52:
                c = bot
            d = n[0] * _LIGHT[0] + n[1] * _LIGHT[1] + n[2] * _LIGHT[2]
            b.quad(lo[k], lo[j], hi[j], hi[k], sh(c, 0.94 + 0.32 * d))
    if cap0:
        _cap(b, rows[0], bot or sh(col, 0.88), True)
    if cap1:
        _cap(b, rows[-1], top or sh(col, 1.08), False)


def ball(b, c, r, col, seg=8, sy=1.0, rz=1.0):
    prof = [(0.97, 0.24), (0.80, 0.60), (0.45, 0.89), (0.0, 1.0),
            (-0.45, 0.89), (-0.80, 0.60), (-0.97, 0.24)]
    pts = [(c[0], c[1] + r * sy * ky, c[2]) for (ky, _) in prof]
    radii = [(r * kr, r * kr * rz) for (_, kr) in prof]
    tube(b, pts, radii, col, seg=seg, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)


def rrect(cx, cy, w, h, r=0.0):
    """圆角矩形轮廓（x-y 平面，逆时针）。"""
    hw, hh = w * 0.5, h * 0.5
    r = min(r, hw * 0.9, hh * 0.9)
    if r <= 1e-6:
        return [(cx - hw, cy - hh), (cx + hw, cy - hh),
                (cx + hw, cy + hh), (cx - hw, cy + hh)]
    k = 0.42
    return [(cx - hw, cy - hh + r), (cx - hw + r, cy - hh),
            (cx + hw - r, cy - hh), (cx + hw, cy - hh + r),
            (cx + hw, cy + hh - r), (cx + hw - r, cy + hh),
            (cx - hw + r, cy + hh), (cx - hw, cy + hh - r), ]


def ell(cx, cy, rx, ry, n=12):
    return [(cx + rx * math.cos(math.tau * i / n),
             cy + ry * math.sin(math.tau * i / n)) for i in range(n)]


def rot2(pts, ang, cx=0.0, cy=0.0):
    c, s = math.cos(ang), math.sin(ang)
    return [(cx + (x - cx) * c - (y - cy) * s,
             cy + (x - cx) * s + (y - cy) * c) for (x, y) in pts]


def strip(p0, p1, w, ext0=0.0, ext1=0.0):
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    L = math.hypot(dx, dy) or 1e-6
    nx, ny = -dy / L * w * 0.5, dx / L * w * 0.5
    ux, uy = dx / L, dy / L
    a = (p0[0] - ux * ext0, p0[1] - uy * ext0)
    d = (p1[0] + ux * ext1, p1[1] + uy * ext1)
    return [(a[0] + nx, a[1] + ny), (d[0] + nx, d[1] + ny),
            (d[0] - nx, d[1] - ny), (a[0] - nx, a[1] - ny)]


def profile(b, pts, z0, z1, col):
    """把 x-y 平面上的凸轮廓沿 z 挤出（正面朝 +Z）。
    纯四边契约下 n<4 的轮廓（三角耳）在最长的边上插中点，剪影不变。"""
    pts = list(pts)
    while len(pts) < 4:
        best, bl = 0, -1.0
        for i in range(len(pts)):
            j = (i + 1) % len(pts)
            l = math.hypot(pts[j][0] - pts[i][0], pts[j][1] - pts[i][1])
            if l > bl:
                bl, best = l, i
        j = (best + 1) % len(pts)
        mid = ((pts[best][0] + pts[j][0]) * 0.5, (pts[best][1] + pts[j][1]) * 0.5)
        pts = pts[:j] + [mid] + pts[j:]
    A = [b.v(x, y, z0) for (x, y) in pts]
    B = [b.v(x, y, z1) for (x, y) in pts]
    n = len(pts)
    ia = list(range(n))
    while len(ia) > 4:
        q = ia[:4]
        b.quad(A[q[0]], A[q[3]], A[q[2]], A[q[1]], sh(col, 0.90))
        ib = ia[:4]
        b.quad(B[ib[0]], B[ib[1]], B[ib[2]], B[ib[3]], sh(col, 1.04))
        ia = [ia[3]] + ia[4:] + [ia[0]]
    b.quad(A[ia[0]], A[ia[3]], A[ia[2]], A[ia[1]], sh(col, 0.90))
    b.quad(B[ia[0]], B[ia[1]], B[ia[2]], B[ia[3]], sh(col, 1.04))
    for i in range(n):
        j = (i + 1) % n
        b.quad(A[i], A[j], B[j], B[i], sh(col, 0.96))


def box(b, x0, y0, z0, x1, y1, z1, col):
    b.box(x0, y0, z0, x1, y1, z1, col)


def eyeplate(b, x, y, z, w, h, col):
    b.plate(x, y, z, w, h, (0.0, 0.0, 1.0), col)


# ══════════════════════════════════════════════════════════════════
# A 饥荒剪影（ds）：细长四肢、头大身瘦、手脚夸张、姿态歪斜
# ══════════════════════════════════════════════════════════════════
C_DS_SKIN = Q.hexc("#BFA98C")
C_DS_HAIR = Q.hexc("#3B3128")
C_DS_CLOTH = Q.hexc("#6B5A47")
C_DS_FUR = Q.hexc("#6F675C")
C_DS_FUR_L = Q.hexc("#8B7A63")
C_DS_FUR_D = Q.hexc("#5A4E42")
C_DS_DARK = Q.hexc("#241D18")


def build_ds_human():
    b = Q.QB()
    sk, hair, cloth = C_DS_SKIN, C_DS_HAIR, C_DS_CLOTH
    # 长脚：朝前伸的扁块 + 前趾
    for s in (-1, 1):
        x = s * 0.105
        box(b, x - 0.052, 0.0, 0.015, x + 0.052, 0.092, 0.255, sh(sk, 0.92))
        box(b, x - 0.060, 0.0, 0.245, x + 0.060, 0.098, 0.300, sh(sk, 0.86))
    # 细长腿（4 棱），膝盖略前顶
    for s in (-1, 1):
        tube(b, [(s * 0.092, 0.72, 0.0), (s * 0.100, 0.40, 0.020),
                 (s * 0.104, 0.055, 0.010)],
             [0.045, 0.036, 0.033], sh(sk, 0.88), seg=4, rot=math.pi * 0.25,
             cap0=False, cap1=False)
    # 小胯 + 窄胸（肩向左歪 3 cm）
    prism(b, [(0.66, 0.0, 0.0, 0.075, 0.108), (0.76, 0.006, 0.0, 0.082, 0.118)],
          cloth, 0.02)
    prism(b, [(0.74, 0.006, 0.0, 0.070, 0.112), (0.910, 0.018, 0.006, 0.078, 0.130),
              (1.020, 0.028, 0.010, 0.070, 0.138)],
          cloth, 0.03, top=sh(cloth, 1.10))
    # 细脖
    prism(b, [(1.000, 0.028, 0.010, 0.030, 0.032),
              (1.110, 0.036, 0.016, 0.028, 0.029)], sh(sk, 0.90), 0.0)
    # 大头（下巴窄、腮宽、颅顶收），整体向左上歪
    prism(b, [(1.075, 0.030, 0.020, 0.072, 0.082),
              (1.130, 0.038, 0.022, 0.140, 0.168),
              (1.220, 0.046, 0.020, 0.168, 0.216),
              (1.380, 0.055, 0.012, 0.160, 0.206),
              (1.500, 0.060, 0.004, 0.118, 0.150),
              (1.560, 0.060, 0.000, 0.070, 0.092)],
          sk, 0.05)
    # 发：三撮尖角，左右不等
    prism(b, [(1.500, 0.020, 0.000, 0.055, 0.062),
              (1.612, 0.072, -0.004, 0.020, 0.022)], hair, 0.0)
    prism(b, [(1.505, -0.075, 0.000, 0.045, 0.050),
              (1.582, -0.105, -0.004, 0.016, 0.018)], hair, 0.0)
    prism(b, [(1.515, 0.130, 0.000, 0.040, 0.046),
              (1.596, 0.170, -0.004, 0.014, 0.016)], hair, 0.0)
    # 五官：小而偏，留出大脸
    for s in (-1, 1):
        eyeplate(b, s * 0.082 + 0.046, 1.268, 0.235, 0.050, 0.062, C_DS_DARK)
    eyeplate(b, 0.046, 1.168, 0.232, 0.062, 0.020, C_DS_DARK)
    eyeplate(b, 0.046, 1.218, 0.240, 0.026, 0.046, sh(sk, 0.80))
    # 长臂 + 大手（左手前摆、右手垂）
    for s in (-1, 1):
        zz = 0.070 if s < 0 else 0.010
        tube(b, [(s * 0.040, 1.010, 0.010), (s * 0.252, 0.800, zz),
                 (s * 0.268, 0.640, zz + 0.010)],
             [0.030, 0.027, 0.025], sh(sk, 0.86), seg=4,
             rot=math.pi * 0.25, cap0=False, cap1=False)
        hz = zz + 0.020
        box(b, s * 0.268 - (0.062 if s > 0 else 0.052), 0.455, hz - 0.032,
            s * 0.268 + (0.052 if s > 0 else 0.062), 0.662, hz + 0.032,
            sh(sk, 0.94))
        box(b, s * 0.268 - 0.052, 0.400, hz - 0.030,
            s * 0.268 + 0.052, 0.470, hz + 0.028, sh(sk, 0.86))
    # 破布短裤
    prism(b, [(0.640, 0.0, 0.0, 0.082, 0.118), (0.760, 0.0, 0.0, 0.086, 0.124)],
          sh(cloth, 0.80), 0.02, top=sh(cloth, 1.04))
    return b, "lab_ds_human"


def build_ds_mount():
    b = Q.QB()
    fur, fur_l, dark = C_DS_FUR, C_DS_FUR_L, C_DS_FUR_D
    # 四条极细长腿 + 大蹄
    for sx in (-1, 1):
        for zz in (0.30, -0.34):
            tube(b, [(sx * 0.112, 1.255, zz), (sx * 0.118, 0.640, zz),
                     (sx * 0.120, 0.075, zz)],
                 [0.048, 0.040, 0.036], sh(fur, 0.88), seg=4,
                 rot=math.pi * 0.25, cap0=False, cap1=False)
            box(b, sx * 0.120 - 0.062, 0.0, zz - 0.052,
                sx * 0.120 + 0.062, 0.098, zz + 0.062, sh(fur, 0.72))
    # 瘦长桶身
    tube(b, [(0.0, 1.330, -0.40), (0.0, 1.360, -0.02), (0.0, 1.330, 0.30)],
         [(0.115, 0.150), (0.135, 0.175), (0.110, 0.150)],
         fur, seg=6, ref=(0.0, 1.0, 0.0), cap0=True, cap1=True,
         top=sh(fur_l, 1.10), bot=sh(fur, 0.82))
    # 细颈 + 长头（前伸下探）
    tube(b, [(0.0, 1.395, 0.285), (0.0, 1.640, 0.395)],
         [0.052, 0.048], sh(fur, 0.86), seg=6, ref=(0.0, 1.0, 0.0),
         cap0=False, cap1=False)
    tube(b, [(0.0, 1.700, 0.360), (0.0, 1.640, 0.560), (0.0, 1.560, 0.735)],
         [(0.105, 0.090), (0.090, 0.080), (0.052, 0.048)],
         fur, seg=6, ref=(0.0, 1.0, 0.0), cap0=True, cap1=True,
         top=sh(fur_l, 1.10))
    # 竖耳（两片）+ 尾巴
    for s in (-1, 1):
        prism(b, [(1.600, s * 0.050, 0.330, 0.034, 0.032),
                  (1.880, s * 0.070, 0.300, 0.012, 0.014)], sh(fur, 0.92))
    tube(b, [(0.0, 1.360, -0.350), (0.0, 1.200, -0.520), (0.0, 1.040, -0.585)],
         [0.030, 0.024, 0.012], sh(fur, 0.80), seg=4, ref=(0.0, 1.0, 0.0),
         cap0=False, cap1=True)
    # 眼睛、鼻孔
    for s in (-1, 1):
        eyeplate(b, s * 0.058, 1.700, 0.470, 0.034, 0.044, C_DS_DARK)
        eyeplate(b, s * 0.026, 1.575, 0.788, 0.022, 0.026, C_DS_DARK)
    return b, "lab_ds_mount"


def build_ds_herb():
    b = Q.QB()
    fur, fur_l, dark = C_DS_FUR_L, C_DS_FUR, C_DS_DARK
    for sx in (-1, 1):
        for zz in (0.14, -0.16):
            tube(b, [(sx * 0.072, 0.430, zz), (sx * 0.076, 0.230, zz),
                     (sx * 0.078, 0.040, zz)],
                 [0.023, 0.020, 0.018], sh(fur, 0.88), seg=4,
                 rot=math.pi * 0.25, cap0=False, cap1=False)
            box(b, sx * 0.078 - 0.030, 0.0, zz - 0.030,
                sx * 0.078 + 0.030, 0.040, zz + 0.040, sh(fur, 0.74))
    tube(b, [(0.0, 0.450, -0.30), (0.0, 0.470, -0.02), (0.0, 0.445, 0.24)],
         [(0.095, 0.105), (0.110, 0.120), (0.085, 0.095)],
         fur, seg=6, ref=(0.0, 1.0, 0.0), top=sh(fur, 1.10), bot=sh(fur, 0.84))
    tube(b, [(0.0, 0.505, 0.230), (0.0, 0.585, 0.270)], [0.040, 0.038],
         sh(fur, 0.88), seg=6, ref=(0.0, 1.0, 0.0), cap0=False, cap1=False)
    tube(b, [(0.0, 0.620, 0.245), (0.0, 0.635, 0.360), (0.0, 0.600, 0.455)],
         [(0.090, 0.082), (0.082, 0.076), (0.050, 0.046)],
         fur, seg=6, ref=(0.0, 1.0, 0.0), top=sh(fur, 1.06))
    # 两只超长竖耳（这是 15 m 的识别点）
    for s in (-1, 1):
        prism(b, [(0.615, s * 0.062, 0.240, 0.026, 0.046),
                  (1.010, s * 0.088, 0.225, 0.010, 0.028)], sh(fur, 0.94))
    ball(b, (0.0, 0.470, -0.315), 0.045, sh(fur, 1.06), seg=4)
    for s in (-1, 1):
        eyeplate(b, s * 0.045, 0.640, 0.452, 0.026, 0.034, dark)
    eyeplate(b, 0.0, 0.575, 0.470, 0.020, 0.016, dark)
    return b, "lab_ds_herb"


def build_ds_carn():
    b = Q.QB()
    fur, dark = C_DS_FUR_D, C_DS_DARK
    for sx in (-1, 1):
        for zz in (0.16, -0.16):
            tube(b, [(sx * 0.080, 0.455, zz), (sx * 0.086, 0.240, zz),
                     (sx * 0.088, 0.035, zz)],
                 [0.028, 0.024, 0.021], sh(fur, 0.90), seg=4,
                 rot=math.pi * 0.25, cap0=False, cap1=False)
            box(b, sx * 0.088 - 0.036, 0.0, zz - 0.030,
                sx * 0.088 + 0.036, 0.038, zz + 0.052, sh(fur, 0.88))
    tube(b, [(0.0, 0.490, -0.30), (0.0, 0.505, -0.02), (0.0, 0.480, 0.26)],
         [(0.105, 0.095), (0.120, 0.110), (0.095, 0.085)],
         fur, seg=6, ref=(0.0, 1.0, 0.0),
         top=sh(C_DS_FUR_L, 1.06), bot=sh(fur, 0.84))
    tube(b, [(0.0, 0.540, 0.245), (0.0, 0.610, 0.300)], [0.050, 0.048],
         sh(fur, 0.88), seg=6, ref=(0.0, 1.0, 0.0), cap0=False, cap1=False)
    # 方头 + 长钝吻
    tube(b, [(0.0, 0.660, 0.275), (0.0, 0.665, 0.420), (0.0, 0.630, 0.545)],
         [(0.105, 0.100), (0.092, 0.088), (0.052, 0.060)],
         fur, seg=6, ref=(0.0, 1.0, 0.0), top=sh(C_DS_FUR_L, 1.06))
    # 尖耳（两片三角）
    for s in (-1, 1):
        prism(b, [(0.700, s * 0.072, 0.290, 0.028, 0.030),
                  (0.830, s * 0.086, 0.270, 0.008, 0.010)], sh(fur, 0.94))
    # 粗尾（后扫下垂）
    tube(b, [(0.0, 0.510, -0.310), (0.0, 0.560, -0.470), (0.0, 0.470, -0.600)],
         [0.045, 0.036, 0.014], sh(fur, 0.94), seg=4, ref=(0.0, 1.0, 0.0),
         cap0=False, cap1=True)
    for s in (-1, 1):
        eyeplate(b, s * 0.052, 0.690, 0.455, 0.030, 0.038, dark)
    eyeplate(b, 0.0, 0.612, 0.585, 0.034, 0.020, dark)
    return b, "lab_ds_carn"


# ══════════════════════════════════════════════════════════════════
# B 团子黏土（blob）：圆润无缝、没有直角
#   人：身体+头是一条 10 棱连续面（没有脖子缝）；动物：8 棱桶身 + 球头
# ══════════════════════════════════════════════════════════════════
C_BL_SKIN = Q.hexc("#DDAE86")
C_BL_HAIR = Q.hexc("#5B4636")
C_BL_CLOTH = Q.hexc("#A8503F")
C_BL_FUR = Q.hexc("#8A857D")
C_BL_FUR_L = Q.hexc("#A79C8C")
C_BL_FUR_D = Q.hexc("#6F6A62")
C_BL_DARK = Q.hexc("#2A211A")


def build_blob_human():
    b = Q.QB()
    sk, hair, cloth = C_BL_SKIN, C_BL_HAIR, C_BL_CLOTH
    # 一条面从胯骨到头顶：梨身 → 收颈 → 鼓头，没有任何接缝
    tube(b, [(0.0, 0.250, 0.0), (0.0, 0.400, 0.004), (0.0, 0.560, 0.008),
             (0.0, 0.720, 0.010), (0.0, 0.860, 0.008), (0.0, 0.960, 0.004),
             (0.0, 1.000, 0.002), (0.0, 1.045, 0.002), (0.0, 1.150, 0.006),
             (0.0, 1.270, 0.008), (0.0, 1.390, 0.006), (0.0, 1.480, 0.002),
             (0.0, 1.532, 0.0)],
         [(0.150, 0.170), (0.190, 0.215), (0.205, 0.228), (0.195, 0.215),
          (0.165, 0.182), (0.122, 0.130), (0.104, 0.108), (0.130, 0.140),
          (0.205, 0.230), (0.250, 0.262), (0.232, 0.244), (0.165, 0.176),
          (0.080, 0.086)],
         sk, seg=10, ref=(0.0, 0.0, 1.0),
         top=sh(sk, 1.05), bot=sh(sk, 0.90))
    # 短臂 + 圆手
    for s in (-1, 1):
        tube(b, [(s * 0.168, 0.945, 0.020), (s * 0.238, 0.790, 0.035),
                 (s * 0.258, 0.650, 0.045)],
             [(0.078, 0.070), (0.062, 0.058), (0.052, 0.050)],
             sh(sk, 0.97), seg=6, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
        ball(b, (s * 0.262, 0.590, 0.050), 0.072, sh(sk, 0.99), seg=6, sy=0.95)
    # 短腿 + 压平的圆脚（脚底贴地）
    for s in (-1, 1):
        tube(b, [(s * 0.108, 0.330, 0.005), (s * 0.116, 0.190, 0.010),
                 (s * 0.120, 0.105, 0.012)],
             [(0.090, 0.082), (0.080, 0.074), (0.072, 0.068)],
             sh(sk, 0.95), seg=6, ref=(0.0, 0.0, 1.0), cap0=True, cap1=False)
        tube(b, [(s * 0.120, 0.100, 0.012), (s * 0.122, 0.058, 0.030)],
             [(0.074, 0.070), (0.086, 0.092)], sh(sk, 0.95), seg=6,
             ref=(0.0, 0.0, 1.0), cap0=False, cap1=True)
        ball(b, (s * 0.122, 0.042, 0.042), 0.070, sh(sk, 0.94), seg=6, sy=0.62)
    # 发：包住上半颗头的扁壳
    tube(b, [(0.0, 1.340, 0.0), (0.0, 1.430, 0.002), (0.0, 1.500, 0.0)],
         [(0.268, 0.280), (0.228, 0.240), (0.150, 0.160)],
         hair, seg=8, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
    # 五官
    for s in (-1, 1):
        ball(b, (s * 0.092, 1.238, 0.228), 0.030, C_BL_DARK, seg=6, rz=0.5)
    ball(b, (0.0, 1.150, 0.240), 0.026, sh(sk, 0.78), seg=6, rz=0.5)
    # 短裤：一圈软边（外扩 6 mm）
    tube(b, [(0.0, 0.400, 0.0), (0.0, 0.520, 0.0)],
         [(0.202, 0.226), (0.196, 0.220)], cloth, seg=8, ref=(0.0, 0.0, 1.0),
         cap0=False, cap1=False)
    return b, "lab_blob_human"


def build_blob_mount():
    b = Q.QB()
    fur, fur_l, dark = C_BL_FUR, C_BL_FUR_L, C_BL_DARK
    tube(b, [(0.0, 0.940, -0.620), (0.0, 0.985, -0.200), (0.0, 0.960, 0.240),
             (0.0, 0.900, 0.520)],
         [(0.230, 0.255), (0.300, 0.330), (0.285, 0.315), (0.205, 0.230)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=sh(fur_l, 1.06), bot=sh(fur, 0.88))
    # 四条粗短腿（末段变粗当脚）
    for sx in (-1, 1):
        for zz in (0.400, -0.440):
            tube(b, [(sx * 0.195, 0.800, zz), (sx * 0.205, 0.300, zz),
                     (sx * 0.210, 0.075, zz)],
                 [(0.115, 0.108), (0.098, 0.094), (0.090, 0.088)],
                 sh(fur, 0.93), seg=6, ref=(0.0, 0.0, 1.0),
                 cap0=True, cap1=False)
            ball(b, (sx * 0.210, 0.059, zz), 0.090, sh(fur, 0.96), seg=6, sy=0.68)
    # 头 + 圆吻
    ball(b, (0.0, 1.255, 0.560), 0.275, fur, seg=8, sy=1.02)
    ball(b, (0.0, 1.180, 0.800), 0.150, sh(fur, 0.97), seg=6, sy=0.86)
    for s in (-1, 1):
        ball(b, (s * 0.150, 1.455, 0.500), 0.072, sh(fur, 0.94), seg=6)
        ball(b, (s * 0.095, 1.290, 0.796), 0.034, dark, seg=6, rz=0.5)
    ball(b, (0.0, 1.145, 0.902), 0.040, sh(fur, 0.72), seg=6)
    ball(b, (0.0, 1.060, -0.660), 0.070, sh(fur, 0.94), seg=6)
    return b, "lab_blob_mount"


def build_blob_herb():
    b = Q.QB()
    fur, fur_l, dark = C_BL_FUR_L, C_BL_FUR, C_BL_DARK
    ball(b, (0.0, 0.370, -0.010), 0.230, fur, seg=8, sy=1.12)
    for sx in (-1, 1):
        for zz in (0.115, -0.115):
            tube(b, [(sx * 0.088, 0.240, zz), (sx * 0.092, 0.062, zz)],
                 [(0.052, 0.048), (0.048, 0.046)], sh(fur, 0.94), seg=6,
                 ref=(0.0, 0.0, 1.0), cap0=True, cap1=False)
            ball(b, (sx * 0.092, 0.031, zz), 0.048, sh(fur, 0.96), seg=6, sy=0.66)
    ball(b, (0.0, 0.640, 0.120), 0.185, fur, seg=8, sy=1.04)
    for s in (-1, 1):
        tube(b, [(s * 0.075, 0.750, 0.115), (s * 0.090, 0.960, 0.100)],
             [(0.062, 0.048), (0.050, 0.038)], sh(fur, 0.96), seg=6,
             ref=(0.0, 0.0, 1.0), cap0=True, cap1=False)
        ball(b, (s * 0.090, 0.985, 0.100), 0.048, sh(fur, 1.02), seg=6)
        ball(b, (s * 0.070, 0.665, 0.288), 0.030, dark, seg=6, rz=0.5)
    ball(b, (0.0, 0.585, 0.298), 0.030, sh(fur, 0.70), seg=6)
    ball(b, (0.0, 0.420, -0.245), 0.048, sh(fur, 1.04), seg=6)
    return b, "lab_blob_herb"


def build_blob_carn():
    b = Q.QB()
    fur, fur_l, dark = C_BL_FUR_D, C_BL_FUR, C_BL_DARK
    ball(b, (0.0, 0.400, -0.020), 0.215, fur, seg=8, sy=0.94)
    for sx in (-1, 1):
        for zz in (0.125, -0.135):
            tube(b, [(sx * 0.090, 0.260, zz), (sx * 0.094, 0.060, zz)],
                 [(0.052, 0.048), (0.048, 0.046)], sh(fur, 0.94), seg=6,
                 ref=(0.0, 0.0, 1.0), cap0=True, cap1=False)
            ball(b, (sx * 0.094, 0.031, zz), 0.048, sh(fur, 0.96), seg=6, sy=0.66)
    ball(b, (0.0, 0.590, 0.250), 0.175, fur, seg=8, sy=1.0)
    ball(b, (0.0, 0.545, 0.402), 0.100, sh(fur, 1.00), seg=6, sy=0.85)
    for s in (-1, 1):
        tube(b, [(s * 0.105, 0.715, 0.230), (s * 0.140, 0.835, 0.210)],
             [(0.045, 0.032), (0.026, 0.018)], sh(fur, 0.94), seg=6,
             ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
        ball(b, (s * 0.070, 0.618, 0.398), 0.030, dark, seg=6, rz=0.5)
    ball(b, (0.0, 0.522, 0.494), 0.036, dark, seg=6)
    tube(b, [(0.0, 0.450, -0.220), (0.0, 0.560, -0.380), (0.0, 0.660, -0.430)],
         [(0.075, 0.060), (0.060, 0.050), (0.030, 0.026)],
         sh(fur, 1.02), seg=6, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
    return b, "lab_blob_carn"


# ══════════════════════════════════════════════════════════════════
# C 剪纸纸片（paper）：薄片 + 正面朝向，2.5D
# ══════════════════════════════════════════════════════════════════
C_PP_SKIN = Q.hexc("#E9D3AE")
C_PP_HAIR = Q.hexc("#4A3728")
C_PP_CLOTH = Q.hexc("#A8503F")
C_PP_FUR = Q.hexc("#C9A671")
C_PP_FUR_D = Q.hexc("#A98450")
C_PP_DARK = Q.hexc("#251D17")


def build_paper_human():
    b = Q.QB()
    sk, hair, cloth, dark = C_PP_SKIN, C_PP_HAIR, C_PP_CLOTH, C_PP_DARK
    # 后层：头发（比头大一圈，形成纸片叠层阴影）
    profile(b, rot2(rrect(0.0, 1.300, 0.470, 0.520, 0.150), math.radians(4)),
            -0.030, 0.030, hair)
    # 腿 + 靴（最底层）
    for s in (-1, 1):
        profile(b, strip((s * 0.105, 0.130), (s * 0.100, 0.620), 0.115),
                0.0, 0.022, sh(sk, 0.94))
        profile(b, rrect(s * 0.108, 0.075, 0.150, 0.150, 0.045),
                0.022, 0.048, sh(dark, 1.30))
    # 身体：梯形纸片
    profile(b, [(-0.245, 0.585), (0.245, 0.585), (0.195, 1.045), (-0.195, 1.045)],
            0.0, 0.022, cloth)
    profile(b, [(-0.245, 0.585), (0.245, 0.585), (0.245, 0.665), (-0.245, 0.665)],
            0.0, 0.022, sh(cloth, 0.80))
    # 头（比头发小，居中偏上）
    profile(b, rot2(rrect(0.0, 1.285, 0.400, 0.440, 0.120), math.radians(4)),
            0.022, 0.048, sk)
    # 刘海：头上一层短纸片
    profile(b, rot2(rrect(0.0, 1.470, 0.404, 0.150, 0.05), math.radians(4)),
            0.048, 0.062, sh(hair, 1.06))
    # 手臂（最前层，左右略不对称：右臂抬 6°）
    for s in (-1, 1):
        a0 = (s * 0.180, 1.020)
        a1 = (s * 0.300, 0.640 + (0.02 if s > 0 else 0.0))
        profile(b, strip(a0, a1, 0.105), 0.020, 0.048, sh(sk, 1.01))
        profile(b, rrect(a1[0] - s * 0.004, a1[1] - 0.055, 0.135, 0.135, 0.05),
                0.020, 0.050, sh(sk, 0.96))
    # 五官（贴在脸前 1.4 cm）
    for s in (-1, 1):
        profile(b, rrect(s * 0.075, 1.300, 0.052, 0.070, 0.016),
                0.048, 0.054, dark)
    profile(b, rrect(0.0, 1.205, 0.070, 0.020, 0.008), 0.048, 0.054, dark)
    # 围巾片（横跨胸口，纸片叠层）
    profile(b, rrect(0.0, 1.030, 0.300, 0.070, 0.025), 0.048, 0.066,
            sh(cloth, 1.16))
    return b, "lab_paper_human"


def build_paper_mount():
    b = Q.QB()
    fur, fur_d, dark = C_PP_FUR, C_PP_FUR_D, C_PP_DARK
    z_far, z_near = 0.0, 0.035
    # 远侧两条腿（薄一档）
    for lx in (0.300, -0.300):
        profile(b, strip((lx - 0.02, 0.0), (lx, 0.820), 0.085),
                z_far, z_far + 0.038, sh(fur, 0.86))
        profile(b, rrect(lx, 0.030, 0.105, 0.060, 0.02),
                z_far, z_far + 0.038, sh(fur, 0.78))
    # 身体（椭圆纸片）+ 颈 + 头
    profile(b, ell(0.010, 1.020, 0.470, 0.255, 14), z_near, z_near + 0.030, fur)
    profile(b, strip((0.360, 1.180), (0.470, 1.600), 0.170), z_near, z_near + 0.030,
            sh(fur, 0.97))
    profile(b, rrect(0.540, 1.660, 0.300, 0.190, 0.06), z_near, z_near + 0.030, fur)
    profile(b, rrect(0.700, 1.640, 0.150, 0.120, 0.04), z_near, z_near + 0.030,
            sh(fur, 0.94))
    # 耳（三角）+ 尾（扫条）
    profile(b, [(0.500, 1.740), (0.555, 1.740), (0.535, 1.850)], z_near + 0.004,
            z_near + 0.020, sh(fur, 0.90))
    profile(b, strip((-0.420, 1.130), (-0.640, 0.860), 0.095, 0.0, 0.0),
            z_near, z_near + 0.026, sh(fur, 0.90))
    # 近侧两条腿（更亮，压在身体前面）
    for lx in (0.250, -0.360):
        profile(b, strip((lx - 0.02, 0.0), (lx, 0.860), 0.090),
                z_near - 0.004, z_near + 0.018, sh(fur, 1.02))
        profile(b, rrect(lx, 0.030, 0.110, 0.060, 0.02),
                z_near - 0.004, z_near + 0.018, sh(fur, 0.86))
    # 眼 + 鼻孔（贴在最前）
    profile(b, rrect(0.600, 1.690, 0.040, 0.044, 0.012), z_near + 0.030,
            z_near + 0.036, dark)
    profile(b, rrect(0.735, 1.630, 0.026, 0.026, 0.008), z_near + 0.030,
            z_near + 0.036, dark)
    return b, "lab_paper_mount"


def build_paper_herb():
    b = Q.QB()
    fur, dark = C_PP_FUR_D, C_PP_DARK
    z0, z1 = 0.0, 0.030
    for lx in (0.150, -0.120):
        profile(b, strip((lx, 0.0), (lx + 0.01, 0.420), 0.055), z0, z0 + 0.020,
                sh(fur, 0.86))
    profile(b, ell(0.0, 0.430, 0.300, 0.200, 12), z0, z1, fur)
    profile(b, ell(0.270, 0.590, 0.150, 0.135, 10), z0 + 0.010, z1 + 0.010, fur)
    # 两只长耳（纸片，一根窄一根宽）
    profile(b, strip((0.240, 0.700), (0.205, 1.010), 0.080), z0 + 0.012, z1 + 0.012,
            sh(fur, 1.04))
    profile(b, strip((0.330, 0.700), (0.365, 0.960), 0.070), z0 + 0.012, z1 + 0.012,
            sh(fur, 0.94))
    for lx in (0.230, -0.190):
        profile(b, strip((lx, 0.0), (lx, 0.450), 0.060), z1 - 0.006, z1 + 0.014,
                sh(fur, 1.02))
    # 尾
    profile(b, ell(-0.330, 0.450, 0.060, 0.055, 8), z0, z1, sh(fur, 1.06))
    profile(b, rrect(0.320, 0.615, 0.036, 0.040, 0.01), z1, z1 + 0.008, dark)
    profile(b, rrect(0.400, 0.575, 0.030, 0.026, 0.008), z1, z1 + 0.008, dark)
    return b, "lab_paper_herb"


def build_paper_carn():
    b = Q.QB()
    fur, dark = C_PP_FUR_D, C_PP_DARK
    z0, z1 = 0.0, 0.030
    for lx in (0.230, -0.250):
        profile(b, strip((lx, 0.0), (lx - 0.02, 0.380), 0.060), z0, z0 + 0.020,
                sh(fur, 0.86))
        profile(b, rrect(lx - 0.03, 0.022, 0.090, 0.045, 0.012), z0, z0 + 0.020,
                sh(fur, 0.92))
    profile(b, ell(0.0, 0.400, 0.330, 0.180, 12), z0, z1, fur)
    # 头 + 吻 + 尖耳
    profile(b, ell(0.320, 0.520, 0.165, 0.140, 10), z0 + 0.008, z1 + 0.008, fur)
    profile(b, [(0.420, 0.480), (0.585, 0.455), (0.585, 0.520), (0.420, 0.560)],
            z0 + 0.008, z1 + 0.008, sh(fur, 0.96))
    profile(b, [(0.300, 0.640), (0.380, 0.640), (0.345, 0.760)],
            z0 + 0.012, z1 + 0.012, sh(fur, 0.90))
    # 尾（上翘的折线纸片，从臀后甩出）
    profile(b, [(-0.280, 0.430), (-0.450, 0.500), (-0.480, 0.560), (-0.285, 0.505)],
            z0, z1, sh(fur, 1.04))
    for lx in (0.220, -0.240):
        profile(b, strip((lx, 0.0), (lx, 0.420), 0.065), z1 - 0.006, z1 + 0.014,
                sh(fur, 1.02))
    profile(b, rrect(0.395, 0.545, 0.038, 0.040, 0.01), z1, z1 + 0.010, dark)
    profile(b, rrect(0.520, 0.490, 0.026, 0.026, 0.008), z1, z1 + 0.010, dark)
    return b, "lab_paper_carn"


# ══════════════════════════════════════════════════════════════════
# D 布偶木偶（puppet）：关节外露、缝线、拼接
# ══════════════════════════════════════════════════════════════════
C_PU_WOOD = Q.hexc("#B0834F")
C_PU_WOOD_D = Q.hexc("#8E6538")
C_PU_CLOTH = Q.hexc("#8E6B54")
C_PU_SKIN = Q.hexc("#CFA47C")
C_PU_THREAD = Q.hexc("#2E251C")
C_PU_FUR = Q.hexc("#8B7B66")
C_PU_FUR_L = Q.hexc("#A08C74")
C_PU_DARK = Q.hexc("#241C15")


def _stitch_row(b, y, z, xs, col, w=0.034, h=0.011):
    for x in xs:
        b.plate(x, y, z, w, h, (0.0, 0.0, 1.0), col)


def build_puppet_human():
    b = Q.QB()
    wood, wood_d, cloth, sk = C_PU_WOOD, C_PU_WOOD_D, C_PU_CLOTH, C_PU_SKIN
    thr, dark = C_PU_THREAD, C_PU_DARK
    # 躯干：布套 + 车缝线
    prism(b, [(0.600, 0.0, 0.0, 0.105, 0.165), (0.780, 0.0, 0.0, 0.120, 0.192),
              (0.980, 0.0, 0.0, 0.112, 0.180)], cloth, 0.035,
          top=sh(cloth, 1.10), bot=sh(cloth, 0.86))
    for yy in (0.700, 0.800, 0.900):
        _stitch_row(b, yy, 0.122, [-0.120, -0.060, 0.0, 0.060, 0.120], thr)
    # 木颈钉
    prism(b, [(0.980, 0.0, 0.0, 0.048, 0.048), (1.060, 0.0, 0.0, 0.044, 0.044)],
          wood_d, 0.012)
    # 布头 + 中缝 + 纽扣眼
    prism(b, [(1.060, 0.0, 0.0, 0.115, 0.130), (1.150, 0.0, 0.0, 0.175, 0.205),
              (1.380, 0.0, 0.0, 0.180, 0.222), (1.510, 0.0, 0.0, 0.140, 0.176),
              (1.560, 0.0, 0.0, 0.086, 0.110)], sk, 0.040)
    for yy in (1.090, 1.160, 1.230, 1.300, 1.370, 1.440):
        b.plate(0.0, yy, 0.196, 0.012, 0.040, (0.0, 0.0, 1.0), thr)
    for s in (-1, 1):
        b.plate(s * 0.088, 1.330, 0.188, 0.072, 0.072, (0.0, 0.0, 1.0), dark)
        b.plate(s * 0.088, 1.330, 0.194, 0.020, 0.020, (0.0, 0.0, 1.0),
                sh(dark, 2.6))
        b.plate(s * 0.088, 1.330, 0.199, 0.008, 0.008, (0.0, 0.0, 1.0),
                sh(sk, 1.10))
    b.plate(0.0, 1.205, 0.194, 0.085, 0.014, (0.0, 0.0, 1.0), thr)
    # 四肢：球关节 + 两段木条，段间留 4 mm 缝
    for s in (-1, 1):
        # 布袖：把木肩球和躯干真正连起来（只靠球与躯干相切会留 1~2 mm 缝）
        box(b, s * 0.100, 0.925, -0.060, s * 0.210, 1.020, 0.060, cloth)
        ball(b, (s * 0.170, 1.000, 0.0), 0.064, wood, seg=6)
        tube(b, [(s * 0.170, 0.960, 0.0), (s * 0.203, 0.830, 0.008)],
             [0.042, 0.040], sk, seg=6, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
        ball(b, (s * 0.207, 0.795, 0.010), 0.052, wood, seg=6)
        tube(b, [(s * 0.207, 0.755, 0.010), (s * 0.217, 0.650, 0.016)],
             [0.038, 0.036], sk, seg=6, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
        ball(b, (s * 0.219, 0.620, 0.018), 0.046, wood, seg=6)
        box(b, s * 0.219 - 0.048, 0.490, 0.018 - 0.032,
            s * 0.219 + 0.048, 0.590, 0.018 + 0.032, sh(sk, 0.96))
        box(b, s * 0.219 - 0.042, 0.462, 0.018 - 0.028,
            s * 0.219 + 0.042, 0.496, 0.018 + 0.028, sh(sk, 0.88))
        # 腿
        ball(b, (s * 0.098, 0.600, 0.0), 0.058, wood, seg=6)
        tube(b, [(s * 0.098, 0.560, 0.0), (s * 0.104, 0.400, 0.006)],
             [0.050, 0.048], sk, seg=6, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
        ball(b, (s * 0.104, 0.365, 0.006), 0.052, wood, seg=6)
        tube(b, [(s * 0.104, 0.325, 0.006), (s * 0.108, 0.150, 0.010)],
             [0.046, 0.044], sk, seg=6, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
        ball(b, (s * 0.108, 0.120, 0.010), 0.048, wood, seg=6)
        box(b, s * 0.108 - 0.056, 0.0, 0.010 - 0.048,
            s * 0.108 + 0.056, 0.110, 0.010 + 0.145, sh(sk, 0.92))
    return b, "lab_puppet_human"


def build_puppet_mount():
    b = Q.QB()
    fur, fur_l, wood, wood_d = C_PU_FUR, C_PU_FUR_L, C_PU_WOOD, C_PU_WOOD_D
    tube(b, [(0.0, 1.080, -0.420), (0.0, 1.120, -0.020), (0.0, 1.080, 0.320)],
         [(0.185, 0.205), (0.205, 0.225), (0.170, 0.190)],
         fur, seg=8, ref=(0.0, 1.0, 0.0), top=sh(fur_l, 1.06), bot=sh(fur, 0.86))
    # 四条木偶腿：髋球 / 膝球 / 蹄块
    for sx in (-1, 1):
        for zz in (0.300, -0.330):
            ball(b, (sx * 0.190, 0.960, zz), 0.072, wood, seg=6)
            tube(b, [(sx * 0.190, 0.910, zz), (sx * 0.196, 0.620, zz)],
                 [0.055, 0.052], fur, seg=6, ref=(0.0, 0.0, 1.0),
                 cap0=True, cap1=True)
            ball(b, (sx * 0.198, 0.590, zz), 0.060, wood, seg=6)
            tube(b, [(sx * 0.198, 0.545, zz), (sx * 0.202, 0.180, zz)],
                 [0.050, 0.046], fur, seg=6, ref=(0.0, 0.0, 1.0),
                 cap0=True, cap1=True)
            ball(b, (sx * 0.202, 0.150, zz), 0.052, wood, seg=6)
            box(b, sx * 0.202 - 0.062, 0.0, zz - 0.070,
                sx * 0.202 + 0.062, 0.200, zz + 0.070, wood_d)
    # 颈钉 + 布头 + 纽扣眼 + 缝线
    ball(b, (0.0, 1.250, 0.330), 0.070, wood_d, seg=6)
    tube(b, [(0.0, 1.330, 0.340), (0.0, 1.360, 0.560)],
         [(0.115, 0.105), (0.105, 0.098)],
         fur, seg=8, ref=(0.0, 1.0, 0.0), cap0=True, cap1=True,
         top=sh(fur_l, 1.06))
    ball(b, (0.0, 1.470, 0.500), 0.088, wood_d, seg=6)
    tube(b, [(0.0, 1.560, 0.520), (0.0, 1.560, 0.760), (0.0, 1.520, 0.860)],
         [(0.110, 0.100), (0.100, 0.092), (0.062, 0.058)],
         fur, seg=8, ref=(0.0, 1.0, 0.0), top=sh(fur_l, 1.06))
    for s in (-1, 1):
        b.plate(s * 0.070, 1.600, 0.846, 0.060, 0.060, (0.0, 0.0, 1.0), C_PU_DARK)
        b.plate(s * 0.070, 1.600, 0.851, 0.016, 0.016, (0.0, 0.0, 1.0),
                sh(fur_l, 1.5))
        profile(b, [(s * 0.055, 1.630), (s * 0.115, 1.630), (s * 0.092, 1.820)],
                0.540, 0.568, sh(fur, 0.92))
    # 两段尾巴 + 球关节
    ball(b, (0.0, 1.100, -0.430), 0.058, wood, seg=6)
    tube(b, [(0.0, 1.070, -0.470), (0.0, 1.000, -0.620)],
         [0.045, 0.040], fur, seg=6, ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
    ball(b, (0.0, 0.975, -0.650), 0.048, wood, seg=6)
    tube(b, [(0.0, 0.950, -0.690), (0.0, 0.870, -0.760)],
         [0.034, 0.014], sh(fur, 1.02), seg=6, ref=(0.0, 0.0, 1.0),
         cap0=True, cap1=True)
    return b, "lab_puppet_mount"


def build_puppet_herb():
    b = Q.QB()
    fur, fur_l, wood, wood_d = C_PU_FUR_L, C_PU_FUR, C_PU_WOOD, C_PU_WOOD_D
    ball(b, (0.0, 0.430, -0.010), 0.200, fur, seg=8, sy=1.06)
    for sx in (-1, 1):
        for zz in (0.105, -0.105):
            ball(b, (sx * 0.080, 0.330, zz), 0.048, wood, seg=6)
            tube(b, [(sx * 0.080, 0.295, zz), (sx * 0.084, 0.090, zz)],
                 [0.036, 0.032], sh(fur, 0.94), seg=6, ref=(0.0, 0.0, 1.0),
                 cap0=True, cap1=True)
            box(b, sx * 0.084 - 0.040, 0.0, zz - 0.040,
                sx * 0.084 + 0.040, 0.130, zz + 0.048, wood_d)
    ball(b, (0.0, 0.590, 0.090), 0.052, wood_d, seg=6)
    ball(b, (0.0, 0.650, 0.110), 0.170, fur, seg=8, sy=1.02)
    # 木销长耳
    for s in (-1, 1):
        tube(b, [(s * 0.072, 0.780, 0.105), (s * 0.090, 1.000, 0.095)],
             [(0.055, 0.042), (0.044, 0.034)], sh(fur, 1.04), seg=6,
             ref=(0.0, 0.0, 1.0), cap0=True, cap1=True)
        ball(b, (s * 0.090, 0.760, 0.105), 0.046, wood, seg=6)
    for s in (-1, 1):
        b.plate(s * 0.066, 0.675, 0.272, 0.050, 0.050, (0.0, 0.0, 1.0), C_PU_DARK)
        b.plate(s * 0.066, 0.675, 0.277, 0.014, 0.014, (0.0, 0.0, 1.0),
                sh(fur_l, 1.6))
        b.plate(s * 0.080, 0.590, 0.262, 0.060, 0.012, (0.0, 0.0, 1.0),
                C_PU_THREAD)
    ball(b, (0.0, 0.470, -0.215), 0.050, wood_d, seg=6)
    return b, "lab_puppet_herb"


def build_puppet_carn():
    b = Q.QB()
    fur, fur_l, wood, wood_d = C_PU_FUR, C_PU_FUR_L, C_PU_WOOD, C_PU_WOOD_D
    ball(b, (0.0, 0.400, -0.010), 0.190, fur, seg=8, sy=0.94)
    for sx in (-1, 1):
        for zz in (0.120, -0.120):
            ball(b, (sx * 0.086, 0.300, zz), 0.046, wood, seg=6)
            tube(b, [(sx * 0.086, 0.265, zz), (sx * 0.090, 0.085, zz)],
                 [0.034, 0.030], sh(fur, 0.94), seg=6, ref=(0.0, 0.0, 1.0),
                 cap0=True, cap1=True)
            box(b, sx * 0.090 - 0.042, 0.0, zz - 0.038,
                sx * 0.090 + 0.042, 0.120, zz + 0.062, wood_d)
    ball(b, (0.0, 0.530, 0.190), 0.050, wood_d, seg=6)
    ball(b, (0.0, 0.590, 0.230), 0.165, fur, seg=8, sy=1.0)
    tube(b, [(0.0, 0.560, 0.340), (0.0, 0.535, 0.455)],
         [(0.090, 0.082), (0.052, 0.050)], sh(fur, 1.02), seg=6,
         ref=(0.0, 1.0, 0.0), cap0=True, cap1=True)
    for s in (-1, 1):
        profile(b, [(s * 0.070, 0.710), (s * 0.130, 0.720), (s * 0.108, 0.815)],
                0.190, 0.225, sh(fur, 0.92))
        b.plate(s * 0.062, 0.610, 0.372, 0.046, 0.046, (0.0, 0.0, 1.0), C_PU_DARK)
        b.plate(s * 0.062, 0.610, 0.377, 0.012, 0.012, (0.0, 0.0, 1.0),
                sh(fur_l, 1.6))
        b.plate(s * 0.072, 0.545, 0.360, 0.052, 0.012, (0.0, 0.0, 1.0),
                C_PU_THREAD)
    # 两段尾巴
    ball(b, (0.0, 0.450, -0.060), 0.050, wood, seg=6)
    tube(b, [(0.0, 0.460, -0.070), (0.0, 0.540, -0.240), (0.0, 0.620, -0.400)],
         [0.040, 0.036, 0.032], sh(fur, 1.02), seg=6, ref=(0.0, 0.0, 1.0),
         cap0=True, cap1=True)
    ball(b, (0.0, 0.650, -0.405), 0.040, wood, seg=6)
    tube(b, [(0.0, 0.680, -0.430), (0.0, 0.740, -0.520)],
         [0.026, 0.010], sh(fur_l, 1.04), seg=6, ref=(0.0, 0.0, 1.0),
         cap0=True, cap1=True)
    return b, "lab_puppet_carn"


# ══════════════════════════════════════════════════════════════════
# 导出 + 黑白剪影
# ══════════════════════════════════════════════════════════════════
BUILDERS = {
    "ds_human": build_ds_human, "ds_mount": build_ds_mount,
    "ds_herb": build_ds_herb, "ds_carn": build_ds_carn,
    "blob_human": build_blob_human, "blob_mount": build_blob_mount,
    "blob_herb": build_blob_herb, "blob_carn": build_blob_carn,
    "paper_human": build_paper_human, "paper_mount": build_paper_mount,
    "paper_herb": build_paper_herb, "paper_carn": build_paper_carn,
    "puppet_human": build_puppet_human, "puppet_mount": build_puppet_mount,
    "puppet_herb": build_puppet_herb, "puppet_carn": build_puppet_carn,
}


def bb(ob):
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for v in ob.data.vertices:
        w = ob.matrix_world @ v.co
        for i in range(3):
            mn[i] = min(mn[i], w[i])
            mx[i] = max(mx[i], w[i])
    return mn, mx


def sil_render(ob, name, height, span=None):
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE_NEXT"
    sc.render.resolution_x, sc.render.resolution_y = 640, 880
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = "PNG"
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.eevee.taa_render_samples = 8
    # 白底 + 纯黑自发光，忽略一切灯光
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
    # 3/4：正交、从左前上
    cam.location = (3.4, -3.9, height * 0.78)
    cam.rotation_euler = (Vector((0.0, 0.0, height * 0.46)) - cam.location
                          ).to_track_quat("-Z", "Y").to_euler()
    sc.render.filepath = os.path.join(SIL_DIR, "%s_34.png" % name)
    bpy.ops.render.render(write_still=True)
    # 清理
    sc.camera = None
    bpy.data.objects.remove(cam, do_unlink=True)


def main():
    # --factory-startup 会带默认 Cube/Camera/Light；Cube 在正视图里会挡住角色下半身
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    names = [n for n in BUILDERS if (not ONLY or n.split("_")[0] in ONLY)]
    made = []
    for key in names:
        b, name = BUILDERS[key]()
        b.weld(1e-5)
        dup = sum(1 for q in b.q if len(set(q[:4])) < 4)
        if dup:
            print("[lab] WARN %-18s %d degenerate quads" % (name, dup))
        ob = Q.build(name, b)
        n0 = len(ob.data.polygons)
        if ob.data.validate(verbose=False, clean_customdata=False):
            print("[lab] FIXED %-18s polys %d -> %d" % (name, n0, len(ob.data.polygons)))
        mn, mx = bb(ob)
        Q.export_glb(os.path.join(LAB_DIR, name + ".glb"), [ob])
        tris = len(ob.data.polygons) * 2
        print("[lab] %-18s tris=%4d verts=%4d  h=%.3f w=%.3f d=%.3f y0=%.4f"
              % (name, tris, len(b.pos), mx[2] - mn[2], mx[0] - mn[0],
                 mx[1] - mn[1], mn[2]))
        if not NO_RENDER:
            sil_render(ob, name, mx[2] - mn[2],
                       max(mx[2] - mn[2], (mx[0] - mn[0]) * 1.375,
                           (mx[1] - mn[1]) * 1.375))
        bpy.data.objects.remove(ob, do_unlink=True)
        made.append(name)
    print("[lab] done %d assets -> %s" % (len(made), LAB_DIR))


main()
