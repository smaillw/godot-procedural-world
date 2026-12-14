# -*- coding: utf-8 -*-
"""world2 资产集：峡谷梯田部落（柔和多面体语言，纯四边形）

用法：
  blender -b -P build_w2.py -- --export D:\\游戏\\建模\\godot\\assets\\w2
  blender -b -P build_w2.py -- --preview D:\\游戏\\建模\\_work\\w2\\prev
  blender -b -P build_w2.py -- --export <dir> --only tree

铁律：纯手写四边形 / Shade Flat / per-corner 顶点色 / backface culling 开
"""
import bpy
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import w2lib as L

TAU = math.pi * 2.0
hexc = L.hexc
sh = L.sh
mix = L.mixcol

# ---------------------------------------------------------------------------
# 色板：峡谷梯田 · 唯美（低饱和、青绿对暖土、明度分档清楚）
# ---------------------------------------------------------------------------
SAND     = hexc('#DCCBA6')
SAND_D   = hexc('#BFA983')
SOIL     = hexc('#7E5F41')
SOIL_D   = hexc('#5C432D')
SOIL_L   = hexc('#9A7852')
GRASS    = hexc('#6F9355')
GRASS_D  = hexc('#4F6F43')
GRASS_L  = hexc('#93B375')
STONE    = hexc('#8D8B94')
STONE_D  = hexc('#6A6874')
STONE_L  = hexc('#ABA9B2')
STONE_W  = hexc('#9E8C79')
ROCK_R   = hexc('#8F6C5A')
BARK     = hexc('#6C5441')
BARK_D   = hexc('#4B392B')
BARK_L   = hexc('#8A6E52')
LEAF     = hexc('#5D8B4F')
LEAF_D   = hexc('#3F6C3D')
LEAF_L   = hexc('#81AA61')
LEAF_B   = hexc('#6E9A5A')
THATCH   = hexc('#C2A66A')
THATCH_D = hexc('#9B8151')
THATCH_L = hexc('#D6BC84')
CLAY     = hexc('#C18B67')
CLAY_D   = hexc('#9D6B4F')
WATER    = hexc('#84BBC7')
WATER_D  = hexc('#4F8DA1')
WATER_L  = hexc('#A9D6DC')
FOAM     = hexc('#E9F2F0')
LIT      = hexc('#FFC177')
CLOTH    = hexc('#A87C6B')
CLOTH_D  = hexc('#8A6253')
BONE     = hexc('#DCD2BE')


def tr(b, dx=0.0, dy=0.0, dz=0.0, s=1.0):
    """平移缩放后返回 b（就地改顶点）。"""
    for k in range(len(b.pos)):
        p = b.pos[k]
        b.pos[k] = (p[0] * s + dx, p[1] * s + dy, p[2] * s + dz)
    return b


# ===========================================================================
# 地面拼块（3 m）
# ===========================================================================
def b_tile_grass(rng):
    b = L.QB()
    b.qbox(-1.5, -0.06, -1.5, 1.5, 0.02, 1.5, GRASS, top=GRASS_L,
           bot=SOIL_D)
    # 表面 4 个小起伏（读作地形不是纸）
    for i, (ox, oz) in enumerate([(-0.6, -0.6), (0.6, -0.5), (-0.5, 0.6),
                                  (0.6, 0.6)]):
        b.qbox(ox - 0.55, 0.02, oz - 0.55, ox + 0.55, 0.06, oz + 0.55,
               GRASS, top=mix(GRASS_L, GRASS, 0.35 + 0.25 * (i % 2)))
    return b


def b_tile_soil(rng):
    b = L.QB()
    b.qbox(-1.5, -0.06, -1.5, 1.5, 0.02, 1.5, SOIL, top=SOIL_L, bot=SOIL_D)
    for i, (ox, oz) in enumerate([(-0.55, -0.55), (0.6, -0.45), (-0.45, 0.62),
                                  (0.62, 0.58)]):
        b.qbox(ox - 0.6, 0.02, oz - 0.55, ox + 0.6, 0.05, oz + 0.55,
               SOIL, top=mix(SOIL_L, SOIL, 0.4 + 0.2 * (i % 2)))
    return b


def b_tile_stone(rng):
    b = L.QB()
    b.qbox(-1.5, -0.06, -1.5, 1.5, 0.03, 1.5, STONE_D, top=STONE, bot=STONE_D)
    # 铺石缝：4 块石板
    for i in range(2):
        for j in range(2):
            x0 = -1.42 + i * 1.45
            z0 = -1.42 + j * 1.45
            k = 0.94 + 0.10 * ((i + j) % 2)
            b.qbox(x0 + 0.05, 0.03, z0 + 0.05, x0 + 1.36, 0.075, z0 + 1.36,
                   mix(STONE, STONE_L, 0.4), top=sh(STONE_L, k))
    return b


# ===========================================================================
# 树
# ===========================================================================
def _trunk(b, h, r0, r1, segs=8, lean=0.0, col=BARK, roots=5, root_r=1.0):
    pts = []
    radii = []
    steps = 6
    for i in range(steps + 1):
        t = float(i) / steps
        pts.append((lean * t * t * 0.9, h * t, lean * 0.4 * math.sin(t * 2.4)))
        radii.append((r0 * (1.0 - t) ** 0.72 + r1))
    b.tube(pts, radii, sides=segs, col=col)
    # 板根
    for i in range(roots):
        a = TAU * i / roots + 0.3
        rr = root_r * (0.45 + 0.3 * (i % 2))
        b.tube([(math.cos(a) * r0 * 0.5, 0.10, math.sin(a) * r0 * 0.5),
                (math.cos(a) * rr * 0.6, 0.05, math.sin(a) * rr * 0.6),
                (math.cos(a) * rr * 1.25, -0.05, math.sin(a) * rr * 1.25)],
               [r0 * 0.55, r0 * 0.30, r0 * 0.08], sides=5, col=BARK_D)


def _canopy(b, lobes, rng, rings=6, segs=10, amp=0.20):
    for (cx, cy, cz, r, sq, col) in lobes:
        b.sball((cx, cy, cz), r, rng, rings=rings, segs=segs, squash=sq,
                amp=amp, col=col, col_top=sh(col, 1.16),
                col_bot=sh(col, 0.55))


def b_tree_broad(rng):
    """阔叶：收分主干 + 3 条大枝 + 5 团冠（直径 ~7 m / 高 ~9 m）"""
    b = L.QB()
    H = 6.4
    _trunk(b, H, 0.42, 0.11, segs=9, roots=5, root_r=1.0)
    for i in range(3):
        a = TAU * i / 3.0 + 0.5
        b.tube([(0.0, H * 0.55, 0.0),
                (math.cos(a) * 1.5, H * 0.80, math.sin(a) * 1.5),
                (math.cos(a) * 2.6, H * 0.95, math.sin(a) * 2.6)],
               [0.20, 0.13, 0.07], sides=5, col=BARK)
    _canopy(b, [
        (0.0, H + 1.35, 0.0, 2.55, 0.74, LEAF),
        (1.75, H + 0.55, 0.9, 1.95, 0.70, LEAF_D),
        (-1.6, H + 0.75, -0.9, 2.05, 0.72, LEAF_L),
        (0.5, H + 2.35, -1.3, 1.70, 0.76, LEAF_B),
        (-0.8, H + 2.15, 1.4, 1.55, 0.78, LEAF_D),
    ], rng)
    return b


def b_tree_conifer(rng):
    """针叶：直立主干 + 4 层叠锥（高 ~10 m）"""
    b = L.QB()
    H = 8.6
    _trunk(b, H * 0.62, 0.30, 0.08, segs=8, roots=4, root_r=0.7)
    tiers = [(1.55, 1.05, 1.6, LEAF_D), (1.30, 0.80, 3.1, LEAF),
             (1.00, 0.52, 4.6, LEAF_D), (0.68, 0.10, 6.1, LEAF_L)]
    for (r0, r1, y, col) in tiers:
        b.cone((0.0, 0.0, 0.0), r0, r1, y, y + 2.6, segs=9, col=col,
               rng=rng, cap_top=(r1 > 0.2), cap_bot=True, noise=0.05)
    return b


def b_tree_young(rng):
    b = L.QB()
    H = 2.4
    _trunk(b, H, 0.16, 0.06, segs=7, roots=3, root_r=0.35)
    _canopy(b, [
        (0.0, H + 0.75, 0.0, 0.95, 0.85, LEAF),
        (0.45, H + 0.35, 0.3, 0.62, 0.80, LEAF_L),
        (-0.4, H + 0.5, -0.25, 0.55, 0.82, LEAF_D),
    ], rng, rings=5, segs=9)
    return b


def b_tree_snag(rng):
    """枯树：断头主干 + 两根残枝"""
    b = L.QB()
    H = 4.6
    _trunk(b, H, 0.34, 0.14, segs=7, roots=4, root_r=0.6, col=BARK_D)
    b.cone((0.0, 0.0, 0.0), 0.20, 0.02, H, H + 0.55, segs=6, col=BARK_D,
           rng=rng, cap_bot=False, cap_top=True, noise=0.20)
    b.tube([(0.0, H * 0.62, 0.0), (0.9, H * 0.80, 0.25),
            (1.55, H * 0.86, 0.4)], [0.13, 0.08, 0.03], sides=5, col=BARK_D)
    b.tube([(0.0, H * 0.76, 0.0), (-0.7, H * 0.92, -0.35),
            (-1.2, H * 1.0, -0.5)], [0.11, 0.07, 0.03], sides=5, col=BARK_D)
    return b


def b_tree_giant(rng):
    """地标巨树（高 ~15 m）"""
    b = L.QB()
    H = 11.5
    _trunk(b, H, 0.78, 0.20, segs=10, roots=7, root_r=1.9)
    for i in range(5):
        t = 0.42 + 0.10 * i
        a = TAU * i / 5.0 + 0.6
        Lr = 3.4 + 0.8 * rng.random()
        b.tube([(0.0, H * t, 0.0),
                (math.cos(a) * Lr * 0.5, H * t + 1.5, math.sin(a) * Lr * 0.5),
                (math.cos(a) * Lr, H * t + 2.6, math.sin(a) * Lr)],
               [0.28, 0.18, 0.09], sides=5, col=BARK)
    _canopy(b, [
        (0.0, H + 1.1, 0.0, 3.5, 0.72, LEAF),
        (2.4, H + 0.1, 1.1, 2.6, 0.68, LEAF_D),
        (-2.2, H - 0.1, -1.3, 2.5, 0.70, LEAF_L),
        (0.7, H + 2.6, -1.9, 2.2, 0.72, LEAF_B),
        (-1.1, H + 2.2, 2.1, 2.0, 0.74, LEAF_D),
        (1.4, H + 3.6, 0.6, 1.6, 0.78, LEAF_L),
    ], rng, rings=6, segs=11, amp=0.18)
    return b


# ===========================================================================
# 建筑
# ===========================================================================
def b_hut_round(rng):
    """圆屋：石基 + 夯土圆墙 + 草顶 + 门斗 + 烟囱"""
    b = L.QB()
    R = 2.05
    WH = 1.95
    segs = 12
    b.lathe([(R * 1.12, 0.0), (R * 1.13, 0.20), (R * 1.02, 0.30)],
            segs=segs, col=STONE_D, rng=rng, noise=0.03, cap_bot=True)
    b.lathe([(R * 0.99, 0.28), (R * 1.01, 0.95), (R * 0.97, 1.60),
             (R * 0.90, WH)], segs=segs, col=CLAY, rng=rng, noise=0.014)
    # 木箍
    b.lathe([(R * 1.015, 1.04), (R * 1.025, 1.16)], segs=segs, col=BARK,
            rng=rng, noise=0.008)
    # 草顶（出檐 + 缓弧 + 收尖）
    b.lathe([(R * 1.34, WH + 0.02), (R * 1.30, WH + 0.34),
             (R * 1.08, WH + 0.88), (R * 0.74, WH + 1.36),
             (R * 0.36, WH + 1.66), (0.06, WH + 1.80)],
            segs=segs, col=THATCH, rng=rng, noise=0.045, cap_bot=True)
    # 檐口草束（一圈短管，压暗）
    for j in range(segs):
        a = TAU * j / segs
        p0 = (math.cos(a) * (R * 1.34 + 0.06), WH + 0.02,
              math.sin(a) * (R * 1.34 + 0.06))
        p1 = (math.cos(a) * (R * 1.30), WH - 0.20,
              math.sin(a) * (R * 1.30))
        b.tube([p0, p1], [0.085, 0.125], sides=4, col=THATCH_D)
    # 门斗：内凹深洞 + 双柱 + 门楣 + 暖光
    b.qbox(-0.40, 0.30, R * 0.78, 0.40, 1.42, R * 1.0, sh(SOIL_D, 0.42),
           top=sh(SOIL_D, 0.36), bot=sh(SOIL_D, 0.3))
    for sx in (-1, 1):
        b.qbox(sx * 0.42, 0.26, R * 0.90, sx * 0.54, 1.50, R * 1.06, BARK_D)
    b.qbox(-0.58, 1.44, R * 0.90, 0.58, 1.60, R * 1.08, BARK)
    b.qbox(-0.11, 0.32, R * 0.84, 0.11, 0.44, R * 0.88, LIT)
    # 烟囱
    b.tube([(0.0, WH + 1.72, 0.0), (0.26, WH + 2.15, 0.14),
            (0.40, WH + 2.44, 0.22)], [0.16, 0.13, 0.115], sides=5,
           col=STONE_W)
    return b


def b_hut_long(rng):
    """长屋：木骨 + 编壁 + 长弧草顶 + 门廊"""
    b = L.QB()
    W, D, H = 5.2, 3.0, 2.05
    # 石台基
    b.qbox(-W / 2 - 0.22, 0.0, -D / 2 - 0.22, W / 2 + 0.22, 0.26,
           D / 2 + 0.22, STONE_D, top=STONE)
    # 墙体
    b.qbox(-W / 2, 0.26, -D / 2, W / 2, H, D / 2, CLAY, top=CLAY_D)
    # 木骨架：竖柱
    for i in range(6):
        x = -W / 2 + W * i / 5.0
        for sz in (-1, 1):
            b.qbox(x - 0.09, 0.26, sz * (D / 2) - 0.09, x + 0.09, H + 0.06,
                   sz * (D / 2) + 0.09, BARK)
    # 横梁（两道）
    for yy in (0.95, 1.72):
        for sz in (-1, 1):
            b.qbox(-W / 2 - 0.10, yy, sz * (D / 2) - 0.10, W / 2 + 0.10,
                   yy + 0.14, sz * (D / 2) + 0.10, BARK_D)
    # 弧草顶（沿 x 的弧面）
    b.arc_roof(0.0, 0.0, W / 2, D / 2, H, H + 1.55, THATCH, segs=7,
               thick=0.16, ridge_along='x', overhang=0.42, rng=rng,
               gable=True)
    # 门廊：4 柱 + 小顶棚
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.qbox(sx * 0.85 - 0.08, 0.26, sz * 1.95 - 0.08,
                   sx * 0.85 + 0.08, 2.55, sz * 1.95 + 0.08, BARK_D)
    b.qbox(-1.05, 2.55, -2.15, 1.05, 2.72, -1.72, THATCH_D, top=THATCH)
    # 门（内凹深洞 + 暖光）
    b.qbox(-0.55, 0.26, -D / 2 - 0.02, 0.55, 1.62, -D / 2 + 0.06,
           sh(SOIL_D, 0.42))
    b.qbox(-0.10, 0.30, -D / 2 + 0.06, 0.10, 0.44, -D / 2 + 0.10, LIT)
    # 烟孔
    b.qbox(-0.22, H + 1.62, -0.22, 0.22, H + 1.70, 0.22, sh(SOIL_D, 0.5))
    return b


def b_shed(rng):
    """储物棚：单坡草顶 + 三面墙 + 木柱"""
    b = L.QB()
    W, D = 3.0, 2.0
    b.qbox(-W / 2, 0.0, -D / 2, W / 2, 0.18, D / 2, STONE_D, top=STONE)
    b.qbox(-W / 2, 0.18, -D / 2, W / 2, 1.55, -D / 2 + 0.14, CLAY)
    b.qbox(-W / 2, 0.18, -D / 2, -W / 2 + 0.14, 1.55, D / 2, CLAY)
    b.qbox(W / 2 - 0.14, 0.18, -D / 2, W / 2, 1.55, D / 2, CLAY)
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.qbox(sx * (W / 2 - 0.07) - 0.08, 0.18, sz * (D / 2 - 0.07) - 0.08,
                   sx * (W / 2 - 0.07) + 0.08, 2.34, sz * (D / 2 - 0.07) + 0.08,
                   BARK)
    # 单坡顶
    y0, y1 = 2.42, 1.94
    b.plate((-W / 2 - 0.4, y0, D / 2 + 0.35), (W / 2 + 0.4, y0, D / 2 + 0.35),
            (W / 2 + 0.4, y1, -D / 2 - 0.35), (-W / 2 - 0.4, y1, -D / 2 - 0.35),
            sh(THATCH, 1.06))
    b.plate((-W / 2 - 0.4, y0 - 0.14, D / 2 + 0.35),
            (-W / 2 - 0.4, y1 - 0.14, -D / 2 - 0.35),
            (W / 2 + 0.4, y1 - 0.14, -D / 2 - 0.35),
            (W / 2 + 0.4, y0 - 0.14, D / 2 + 0.35), sh(THATCH_D, 0.8))
    return b


def b_terrace_s(rng):
    """小梯田台地（宽 ~5 m，高 1.4 m，弧形挡墙）"""
    return _terrace(rng, R=3.4, H=1.4, segs=11, depth=2.0)


def b_terrace_l(rng):
    """大梯田台地（宽 ~9 m，高 1.9 m）"""
    return _terrace(rng, R=5.4, H=1.9, segs=14, depth=2.8)


def _terrace(rng, R, H, segs, depth):
    b = L.QB()
    a0, a1 = -1.15, 1.15
    rows_y = [0.0, H * 0.40, H * 0.76, H]
    # 外挡墙四带
    for bi in range(len(rows_y) - 1):
        y0, y1 = rows_y[bi], rows_y[bi + 1]
        for i in range(segs):
            t0 = float(i) / segs
            t1 = float(i + 1) / segs
            aa = a0 + (a1 - a0) * t0
            ab = a0 + (a1 - a0) * t1
            ra = R * (1.0 + 0.045 * math.sin(aa * 3.1))
            rb = R * (1.0 + 0.045 * math.sin(ab * 3.1))
            bulge0 = 0.10 * (1.0 - y0 / H)
            bulge1 = 0.10 * (1.0 - y1 / H)
            pts = []
            for (ang, rr, yy, bm) in ((aa, ra, y0, bulge0),
                                      (ab, rb, y0, bulge1),
                                      (ab, rb, y1, bulge1),
                                      (aa, ra, y1, bulge0)):
                pts.append(b.v(math.cos(ang) * (rr + bm), yy,
                               math.sin(ang) * (rr + bm)))
            base = STONE if bi == 1 else (STONE_D if bi == 0 else STONE_W)
            b.quad(pts[0], pts[1], pts[2], pts[3],
                   sh(base, 0.93 + 0.10 * (i % 4) / 3.0))
    # 顶面（土 + 草沿）
    top_o = []
    top_i = []
    for i in range(segs + 1):
        t = float(i) / segs
        a = a0 + (a1 - a0) * t
        ro = R * (1.0 + 0.045 * math.sin(a * 3.1)) + 0.10
        ri = ro - depth
        top_o.append(b.v(math.cos(a) * ro, H, math.sin(a) * ro))
        top_i.append(b.v(math.cos(a) * ri, H, math.sin(a) * ri))
    for i in range(segs):
        b.quad(top_o[i], top_o[i + 1], top_i[i + 1], top_i[i],
               sh(GRASS, 0.94 + 0.08 * (i % 3) / 2.0))
    # 内壁
    for i in range(segs):
        t = float(i) / segs
        a = a0 + (a1 - a0) * t
        ro = R * (1.0 + 0.045 * math.sin(a * 3.1)) + 0.10
        ri = ro - depth
        b.quad(b.v(math.cos(a) * ri, H, math.sin(a) * ri),
               b.v(math.cos(a) * ri, 0.0, math.sin(a) * ri),
               b.v(math.cos(a) * ro, 0.0, math.sin(a) * ro),
               b.v(math.cos(a) * ro, H, math.sin(a) * ro), sh(SOIL_D, 0.7))
    # 两端封头
    for idx, flip in ((0, False), (segs, True)):
        t = float(idx) / segs
        a = a0 + (a1 - a0) * t
        ro = R * (1.0 + 0.045 * math.sin(a * 3.1)) + 0.10
        ri = ro - depth
        p_o_t = b.v(math.cos(a) * ro, H, math.sin(a) * ro)
        p_i_t = b.v(math.cos(a) * ri, H, math.sin(a) * ri)
        p_o_b = b.v(math.cos(a) * ro, 0.0, math.sin(a) * ro)
        p_i_b = b.v(math.cos(a) * ri, 0.0, math.sin(a) * ri)
        if not flip:
            b.quad(p_o_b, p_i_b, p_i_t, p_o_t, sh(SOIL, 0.86))
        else:
            b.quad(p_i_b, p_o_b, p_o_t, p_i_t, sh(SOIL, 0.86))
    return b


def b_stairs(rng):
    """石阶：5 级实心阶梯 + 两侧颊石"""
    b = L.QB()
    n = 5
    riser, tread = 0.26, 0.34
    W = 1.5
    for i in range(n):
        y1 = (i + 1) * riser
        z0 = -0.9 + i * tread
        b.qbox(-W / 2, 0.0, z0, W / 2, y1, z0 + tread + 0.02,
               STONE if i % 2 else STONE_W, top=STONE_L)
    for sx in (-1, 1):
        b.qbox(sx * (W / 2) - 0.11, 0.0, -0.95, sx * (W / 2) + 0.11,
               (n * riser) + 0.14, -0.9 + n * tread + 0.06, STONE_D)
    return b


# ===========================================================================
# 岩石 / 植被 / 道具
# ===========================================================================
def b_rock_a(rng):
    b = L.QB()
    b.sball((0, 0.42, 0), 0.95, rng, rings=5, segs=8, squash=0.72, amp=0.30,
            col=STONE, col_top=STONE_L, col_bot=STONE_D)
    b.sball((0.62, 0.28, 0.34), 0.42, rng, rings=4, segs=7, squash=0.66,
            amp=0.28, col=STONE_W if False else STONE_D)
    return b


def b_rock_b(rng):
    b = L.QB()
    b.sball((0, 0.30, 0), 0.62, rng, rings=4, segs=7, squash=0.66, amp=0.32,
            col=STONE_W, col_top=STONE_L, col_bot=STONE_D)
    return b


def b_rock_c(rng):
    b = L.QB()
    # 层状岩（三段错位扁块，读作页岩）
    for i in range(3):
        w = 0.85 - 0.16 * i
        b.qbox(-w, i * 0.24, -w * 0.72, w, i * 0.24 + 0.22, w * 0.72,
               mix(ROCK_R, STONE_W, i * 0.3),
               top=sh(mix(ROCK_R, STONE_L, 0.3 + i * 0.2), 1.0))
    return b


def b_shrub(rng):
    b = L.QB()
    for i in range(4):
        a = TAU * i / 4.0 + 0.4
        r = 0.34 + 0.12 * rng.random()
        b.sball((math.cos(a) * 0.30, 0.34 + 0.10 * (i % 2),
                 math.sin(a) * 0.30), r, rng, rings=4, segs=8, squash=0.86,
                amp=0.24, col=LEAF_D if i % 2 else LEAF,
                col_top=LEAF_L, col_bot=sh(LEAF_D, 0.7))
    b.sball((0, 0.44, 0), 0.46, rng, rings=4, segs=8, squash=0.82, amp=0.22,
            col=LEAF, col_top=LEAF_L, col_bot=sh(LEAF_D, 0.7))
    return b


def b_grass(rng):
    """草丛：7 片斜叶扇（4 顶点薄片带厚度感，靠明暗读）"""
    b = L.QB()
    for i in range(7):
        a = TAU * i / 7.0 + rng.random() * 0.4
        h = 0.34 + 0.16 * rng.random()
        lean = 0.16 + 0.12 * rng.random()
        x0, z0 = math.cos(a) * 0.06, math.sin(a) * 0.06
        x1, z1 = math.cos(a) * lean, math.sin(a) * lean
        w = 0.055 + 0.02 * rng.random()
        ca = (-math.sin(a) * w, 0.0, math.cos(a) * w)
        p0 = (x0 - ca[0], 0.0, z0 - ca[2])
        p1 = (x0 + ca[0], 0.0, z0 + ca[2])
        p2 = (x1 + ca[0] * 0.5, h, z1 + ca[2] * 0.5)
        p3 = (x1 - ca[0] * 0.5, h, z1 - ca[2] * 0.5)
        col = GRASS_L if i % 3 else GRASS
        b.plate(p0, p1, p2, p3, sh(col, 0.9 + 0.16 * (i % 2)))
        # 背面（薄叶要双面可见 -> 用反向面再画一次）
        b.plate(p3, p2, p1, p0, sh(col, 0.78))
    return b


def b_grass_tall(rng):
    b = L.QB()
    for i in range(9):
        a = TAU * i / 9.0 + rng.random() * 0.3
        h = 0.62 + 0.26 * rng.random()
        lean = 0.20 + 0.18 * rng.random()
        x0, z0 = math.cos(a) * 0.07, math.sin(a) * 0.07
        x1, z1 = math.cos(a) * lean, math.sin(a) * lean
        w = 0.05 + 0.02 * rng.random()
        ca = (-math.sin(a) * w, 0.0, math.cos(a) * w)
        col = mix(GRASS, THATCH, 0.30) if i % 2 else GRASS
        b.plate((x0 - ca[0], 0, z0 - ca[2]), (x0 + ca[0], 0, z0 + ca[2]),
                (x1 + ca[0] * 0.4, h, z1 + ca[2] * 0.4),
                (x1 - ca[0] * 0.4, h, z1 - ca[2] * 0.4), col)
        b.plate((x1 - ca[0] * 0.4, h, z1 - ca[2] * 0.4),
                (x1 + ca[0] * 0.4, h, z1 + ca[2] * 0.4),
                (x0 + ca[0], 0, z0 + ca[2]), (x0 - ca[0], 0, z0 - ca[2]),
                sh(col, 0.8))
    return b


def b_fern(rng):
    b = L.QB()
    for i in range(6):
        a = TAU * i / 6.0 + 0.2
        h = 0.34 + 0.10 * rng.random()
        lean = 0.42 + 0.10 * rng.random()
        dirx, dirz = math.cos(a), math.sin(a)
        # 三段折线，越远越低（蕨类披针）
        pts = [(0.0, 0.02, 0.0),
               (dirx * lean * 0.42, h * 0.86, dirz * lean * 0.42),
               (dirx * lean, h * 0.46, dirz * lean)]
        w = 0.10
        for k in range(2):
            p0, p1 = pts[k], pts[k + 1]
            ca = (-dirz * w, 0.0, dirx * w)
            b.plate((p0[0] - ca[0], p0[1], p0[2] - ca[2]),
                    (p0[0] + ca[0], p0[1], p0[2] + ca[2]),
                    (p1[0] + ca[0], p1[1], p1[2] + ca[2]),
                    (p1[0] - ca[0], p1[1], p1[2] - ca[2]),
                    sh(LEAF_D if k else LEAF, 1.0 if k else 0.86))
            b.plate((p1[0] - ca[0], p1[1], p1[2] - ca[2]),
                    (p1[0] + ca[0], p1[1], p1[2] + ca[2]),
                    (p0[0] + ca[0], p0[1], p0[2] + ca[2]),
                    (p0[0] - ca[0], p0[1], p0[2] - ca[2]),
                    sh(LEAF_D, 0.74))
            w *= 0.72
    return b


def b_deadwood(rng):
    b = L.QB()
    b.tube([(-1.1, 0.11, -0.10), (-0.2, 0.13, 0.02), (0.7, 0.12, 0.06),
            (1.15, 0.10, -0.06)], [0.14, 0.16, 0.15, 0.12], sides=6,
           col=BARK_D)
    b.tube([(0.2, 0.13, 0.0), (0.35, 0.26, 0.26), (0.5, 0.30, 0.48)],
           [0.08, 0.06, 0.03], sides=5, col=BARK_D)
    return b


def b_fence(rng):
    """编篱：5 竖桩 + 3 道横条目（穿越前后）"""
    b = L.QB()
    LEN = 3.2
    for i in range(5):
        x = -LEN / 2 + LEN * i / 4.0
        b.qbox(x - 0.055, -0.10, -0.05, x + 0.055, 0.98 + 0.06 * (i % 2),
               0.05, BARK_D, top=sh(BARK_D, 1.2))
    for k, yy in enumerate((0.34, 0.62, 0.88)):
        sag = 0.03
        for i in range(4):
            x0 = -LEN / 2 + LEN * i / 4.0
            x1 = x0 + LEN / 4.0
            b.qbox(x0 - 0.04, yy - 0.045 - sag * (i % 2), 0.075,
                   x1 + 0.04, yy + 0.045 - sag * (i % 2), 0.115, BARK)
            b.qbox(x0 - 0.04, yy - 0.045 - sag * ((i + 1) % 2), -0.115,
                   x1 + 0.04, yy + 0.045 - sag * ((i + 1) % 2), -0.075,
                   sh(BARK, 0.9))
    return b


def b_fence_gate(rng):
    b = L.QB()
    for sx in (-1, 1):
        b.qbox(sx * 0.95 - 0.075, -0.10, -0.075, sx * 0.95 + 0.075, 1.32,
               0.075, BARK_D)
    # 门扇
    for k, yy in enumerate((0.30, 0.58, 0.86, 1.10)):
        b.qbox(-0.82, yy, -0.04, 0.82, yy + 0.10, 0.04, BARK)
    b.qbox(-0.06, 0.28, -0.06, 0.06, 1.22, 0.06, BARK_D)
    # 门闩
    b.qbox(-0.9, 0.70, 0.06, 0.30, 0.78, 0.12, BARK_L)
    return b


def b_totem(rng):
    """图腾柱：三段层叠面具 + 两侧翼板 + 顶骨角"""
    b = L.QB()
    b.qbox(-0.34, 0.0, -0.30, 0.34, 0.30, 0.30, STONE_D, top=STONE)
    z0 = 0.30
    for i in range(3):
        h = 0.78 - 0.06 * i
        w = 0.42 - 0.05 * i
        col = mix(BARK, CLAY, 0.25 + 0.25 * i)
        b.qbox(-w, z0, -w * 0.72, w, z0 + h, w * 0.72, col, top=sh(col, 1.12))
        # 眉脊
        b.qbox(-w * 1.05, z0 + h - 0.16, -w * 0.80, w * 1.05, z0 + h - 0.02,
               -w * 0.55, sh(col, 1.2))
        # 眼窝（压暗）
        for sx in (-1, 1):
            b.qbox(sx * w * 0.52 - 0.10, z0 + h - 0.42, -w * 0.78,
                   sx * w * 0.52 + 0.10, z0 + h - 0.22, -w * 0.58,
                   sh(SOIL_D, 0.30))
        # 前伸鼻
        b.qbox(-0.06, z0 + 0.12, -w * 1.05, 0.06, z0 + h - 0.18,
               -w * 0.72, sh(col, 1.06))
        z0 += h + 0.04
    # 翼板
    for sx in (-1, 1):
        for k in range(3):
            yy = 0.72 + k * 0.42
            b.qbox(sx * 0.40, yy, -0.05, sx * (0.95 - k * 0.10), yy + 0.34,
                   0.05, mix(THATCH_D, BONE, 0.3))
    # 顶骨角
    b.cone((0.0, 0.0, 0.0), 0.16, 0.02, z0, z0 + 0.46, segs=6, col=BONE,
           rng=rng, cap_bot=True, cap_top=True, noise=0.1)
    return b


def b_bridge(rng):
    """小木桥：7 块横板 + 两侧纵梁 + 4 立柱"""
    b = L.QB()
    SPAN = 4.2
    for i in range(7):
        x = -SPAN / 2 + SPAN * (i + 0.5) / 7.0
        hump = 0.16 * math.sin((i + 0.5) / 7.0 * math.pi)
        b.qbox(x - SPAN / 14.0 + 0.03, 0.30 + hump, -0.72, x + SPAN / 14.0 - 0.03,
               0.38 + hump, 0.72, BARK, top=sh(BARK_L, 1.1))
    for sz in (-1, 1):
        b.qbox(-SPAN / 2 - 0.12, 0.14, sz * 0.72 - 0.07, SPAN / 2 + 0.12,
               0.32, sz * 0.72 + 0.07, BARK_D)
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.qbox(sx * (SPAN / 2 - 0.18) - 0.06, 0.34, sz * 0.66 - 0.05,
                   sx * (SPAN / 2 - 0.18) + 0.06, 0.92, sz * 0.66 + 0.05,
                   BARK_D)
    for sz in (-1, 1):
        b.qbox(-SPAN / 2, 0.88, sz * 0.66 - 0.045, SPAN / 2, 0.96,
               sz * 0.66 + 0.045, BARK)
    return b


def b_fire(rng):
    """篝火：石圈 + 柴堆 + 火焰"""
    b = L.QB()
    for i in range(8):
        a = TAU * i / 8.0
        b.sball((math.cos(a) * 0.52, 0.10, math.sin(a) * 0.52),
                0.17 + 0.04 * (i % 3), rng, rings=4, segs=6, squash=0.7,
                amp=0.25, col=STONE_W)
    for i in range(5):
        a = TAU * i / 5.0 + 0.3
        b.tube([(math.cos(a) * 0.30, 0.10, math.sin(a) * 0.30),
                (math.cos(a) * 0.10, 0.30, math.sin(a) * 0.10),
                (math.cos(a + 2.0) * 0.12, 0.06, math.sin(a + 2.0) * 0.12)],
               [0.055, 0.05, 0.045], sides=5, col=BARK_D)
    # 火焰（三层锥，明度递减）
    b.cone((0, 0.0, 0), 0.26, 0.02, 0.22, 0.86, segs=6, col=LIT, rng=rng,
           cap_bot=False, cap_top=True, noise=0.16)
    b.cone((0, 0.0, 0), 0.15, 0.01, 0.30, 1.05, segs=6,
           col=sh(LIT, 1.35), rng=rng, cap_bot=False, cap_top=True,
           noise=0.20)
    return b


def b_rack(rng):
    """晾架：三柱 + 两横杆 + 挂布"""
    b = L.QB()
    for sx in (-1, 0, 1):
        b.qbox(sx * 0.95 - 0.06, -0.08, -0.06, sx * 0.95 + 0.06, 1.62,
               0.06, BARK_D)
    for yy in (1.28, 1.54):
        b.qbox(-1.12, yy, -0.05, 1.12, yy + 0.09, 0.05, BARK)
    # 挂布（两侧各一片，带垂坠）
    for sx in (-1, 1):
        b.plate((sx * 0.42, 1.30, 0.02), (sx * 1.00, 1.30, 0.02),
                (sx * 1.00, 0.72, 0.10), (sx * 0.42, 0.80, 0.10),
                CLOTH if sx < 0 else CLOTH_D)
    return b


def b_ladder(rng):
    """独木梯：两侧纵梁 + 6 级踏步"""
    b = L.QB()
    H = 2.4
    for sx in (-1, 1):
        b.qbox(sx * 0.30 - 0.05, -0.06, -0.10, sx * 0.30 + 0.05, H, 0.10,
               BARK_D)
        b.qbox(sx * 0.30 - 0.05, -0.06, 0.10, sx * 0.30 + 0.05, H, 0.14,
               BARK_D)
    for i in range(6):
        y = 0.24 + i * 0.38
        b.qbox(-0.30, y, -0.02, 0.30, y + 0.09, 0.07, BARK)
    return b


def b_fall(rng):
    return P_build_fall(rng)


def P_build_fall(rng):
    """瀑布：崖壁 + 岩唇 + 水帘 + 潭 + 水花"""
    b = L.QB()
    W = 2.2
    LIP = 2.30
    POOL = 0.30
    for i in range(5):
        t = (i + 0.5) / 5.0
        x = -W + 2 * W * t
        w = W / 5.0 * 0.98
        b.qbox(x - w / 2, 0.0, -1.30, x + w / 2, LIP - 0.30, -0.30,
               STONE_D if i % 2 else ROCK_R)
        b.qbox(x - w / 2, LIP - 0.30, -0.42, x + w / 2, LIP + 0.14, 0.10,
               STONE_W if i % 2 else STONE)
    segs_x = 9
    rows = []
    steps = 4
    for ri in range(steps + 1):
        t = float(ri) / steps
        yy = LIP - 0.10 - (LIP - 0.10 - POOL) * t
        zz = 0.06 + 0.62 * (t * t)
        rows.append((yy, zz, 0.055 + 0.05 * t))
    grid = {}
    for ri, (yy, zz, tt) in enumerate(rows):
        for j in range(segs_x + 1):
            t = float(j) / segs_x
            x = -W * 0.90 + 2 * W * 0.90 * t
            grid[(ri, j)] = (b.v(x, yy, zz + tt), b.v(x, yy, zz - tt))
    for ri in range(len(rows) - 1):
        for j in range(segs_x):
            f0, f1 = grid[(ri, j)], grid[(ri, j + 1)]
            g0, g1 = grid[(ri + 1, j)], grid[(ri + 1, j + 1)]
            b.quad(f0[0], f1[0], g1[0], g0[0], sh(WATER, 1.10 - 0.06 * ri))
            b.quad(g0[1], g1[1], f1[1], f0[1], sh(WATER_D, 0.95))
    b.cone((0.0, 0.0, 0.0), 3.6, 3.2, 0.0, POOL - 0.06, segs=8,
           col=STONE_D, rng=rng, noise=0.02, cap_bot=True, cap_top=False)
    b.cone((0.0, 0.0, 0.0), 3.2, 3.0, POOL - 0.08, POOL, segs=8,
           col=WATER, rng=rng, noise=0.01, cap_bot=False, cap_top=True)
    for (cx, cz, r) in [(-0.95, 0.55, 0.42), (0.05, 0.72, 0.55),
                        (1.0, 0.55, 0.38)]:
        b.sball((cx, POOL + 0.10, cz), r, rng, rings=4, segs=8, squash=0.50,
                amp=0.26, col=FOAM, col_top=FOAM, col_bot=sh(FOAM, 0.80))
    for i in range(8):
        a = TAU * i / 8.0 + 0.35
        r = 3.05 + 0.55 * rng.random()
        b.sball((math.cos(a) * r, 0.12, math.sin(a) * r),
                0.36 + 0.18 * rng.random(), rng, rings=4, segs=7,
                squash=0.60, amp=0.30, col=STONE_W)
    b.qbox(2.6, POOL - 0.10, -0.45, 4.6, POOL - 0.02, 0.05, STONE)
    b.qbox(2.6, POOL - 0.04, -0.38, 4.6, POOL, 0.0, WATER)
    return b


def b_pot(rng):
    """陶罐（道具/装饰）"""
    b = L.QB()
    b.lathe([(0.14, 0.0), (0.26, 0.10), (0.30, 0.26), (0.24, 0.42),
             (0.15, 0.50), (0.17, 0.56)], segs=8, col=CLAY, rng=rng,
            noise=0.03, cap_bot=True, cap_top=False)
    return b


# ===========================================================================
REG = [
    ('w2_tile_grass', b_tile_grass, 1),
    ('w2_tile_soil', b_tile_soil, 1),
    ('w2_tile_stone', b_tile_stone, 1),
    ('w2_tree_broad', b_tree_broad, 1),
    ('w2_tree_conifer', b_tree_conifer, 1),
    ('w2_tree_young', b_tree_young, 1),
    ('w2_tree_snag', b_tree_snag, 1),
    ('w2_tree_giant', b_tree_giant, 1),
    ('w2_hut_round', b_hut_round, 1),
    ('w2_hut_long', b_hut_long, 1),
    ('w2_shed', b_shed, 1),
    ('w2_terrace_s', b_terrace_s, 1),
    ('w2_terrace_l', b_terrace_l, 1),
    ('w2_stairs', b_stairs, 1),
    ('w2_rock_a', b_rock_a, 1),
    ('w2_rock_b', b_rock_b, 1),
    ('w2_rock_c', b_rock_c, 1),
    ('w2_shrub', b_shrub, 1),
    ('w2_grass', b_grass, 1),
    ('w2_grass_tall', b_grass_tall, 1),
    ('w2_fern', b_fern, 1),
    ('w2_deadwood', b_deadwood, 1),
    ('w2_fence', b_fence, 1),
    ('w2_fence_gate', b_fence_gate, 1),
    ('w2_totem', b_totem, 1),
    ('w2_bridge', b_bridge, 1),
    ('w2_fire', b_fire, 1),
    ('w2_rack', b_rack, 1),
    ('w2_ladder', b_ladder, 1),
    ('w2_fall', b_fall, 1),
    ('w2_pot', b_pot, 1),
]


def arg(flag, default=""):
    if flag in sys.argv:
        i = sys.argv.index(flag)
        if i + 1 < len(sys.argv):
            return sys.argv[i + 1]
    return default


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    outdir = arg('--export', '')
    prev = arg('--preview', '')
    only = arg('--only', '')
    seed0 = int(arg('--seed', '20261022'))
    mat = L.qmat('W2VCOL', rough=0.94)

    made = []
    for idx, (name, fn, _) in enumerate(REG):
        if only and only not in name:
            continue
        rng = random.Random(seed0 + idx * 101)
        b = fn(rng)
        b.weld(1e-4)
        ob = L.build(name, b, mat, shade_up=0.26, shade_down=0.50,
                     light_k=0.15, shade_base=0.82)
        made.append((name, ob))
        print('[built] %-16s quads=%d verts=%d' % (name, len(b.q), len(b.pos)))

    if outdir:
        os.makedirs(outdir, exist_ok=True)
        for name, ob in made:
            L.export_glb(os.path.join(outdir, name + '.glb'), [ob])
        print('EXPORT_OK n=%d -> %s' % (len(made), outdir))

    if prev:
        os.makedirs(prev, exist_ok=True)
        for name, ob in made:
            for o in bpy.data.objects:
                if o.type == 'MESH':
                    o.hide_render = (o is not ob)
            L.preview(os.path.join(prev, name + '.png'), [ob], res=(700, 700))
        print('PREVIEW_OK n=%d -> %s' % (len(made), prev))


if __name__ == '__main__':
    main()
