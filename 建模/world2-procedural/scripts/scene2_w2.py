# -*- coding: utf-8 -*-
"""world2 场景装配 v2：峡谷梯田部落（真地形高度场 + 资产落地）

- 地形按「沿 X 的河谷 + 两岸阶梯台地」生成，台地是平的、台缘是石砌立面。
- 所有资产用 h(x,z) 取地面高度落地，不再手工填 y。
- 目的：验证 w2 资产集拼在一起是否读得出「峡谷梯田部落」。

用法：
  blender -b -P scene2_w2.py -- --out <png> [--yaw 40] [--pitch 30] [--dist 1.5]
"""
import bpy
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import w2lib as L
import build_w2 as W

TAU = math.pi * 2.0
MAT = None

# ---------------------------------------------------------------- 地形剖面
# 沿 X 延伸的河谷：z 轴上是「南岸台地 / 河 / 北岸台地」
BANDS = [
    (-40.0, -14.0, 2.60),   # 南岸最高台
    (-14.0, -8.0, 1.62),    # 南岸第二台
    (-8.0, -3.30, 0.72),    # 南岸河滩台
    (-3.30, -3.00, 0.0),    # 南岸坡脚
    (-3.00, 3.00, -0.66),   # 河床（宽 6 m）
    (3.00, 3.30, 0.0),      # 北岸坡脚
    (3.30, 9.0, 0.95),      # 北岸第一台（主聚落）
    (9.0, 14.5, 2.05),      # 北岸第二台（仪式台地）
    (14.5, 20.0, 3.15),     # 北岸第三台（梯田）
    (20.0, 40.0, 4.15),     # 北岸高地
]
RIVER_Y = -0.66
WATER_Y = -0.16

# 每台的台面用色（单色，靠面色明暗分层，不再逐格棋盘）
BAND_COL = {
    2.60: None, 1.62: None, 0.72: None, 0.0: None,
    -0.66: None,
    0.95: None, 2.05: None, 3.15: None, 4.15: None,
}


def h_of(z):
    for z0, z1, y in BANDS:
        if z0 <= z < z1:
            return y
    return 4.10 if z >= 40 else 2.30


def is_flat_edge(z):
    """台缘（需要砌石立面）"""
    for z0, z1, y in BANDS:
        if abs(z - z0) < 1e-6 or abs(z - z1) < 1e-6:
            return True
    return False


def place(b, dx, dy, dz, s=1.0, yaw=0.0):
    """按模型坐标 (x, 高度y, 深度z) 平移/缩放/绕高度轴旋转。

    注意：`QB.v()` 已经把顶点写成 Blender 空间 (x, -z, y)，所以这里的
    旋转与平移都必须在 Blender 空间里做，否则会把高度混进水平轴
    （历史 bug：dy 被加到 p[1] 上、yaw 把 p[2] 当水平轴转，
      结果所有资产被剪切到错误高度，表现为"空中碎片"与"巨树消失"）。
    """
    ca, sa = math.cos(yaw), math.sin(yaw)
    ox, oy, oz = dx, -dz, dy          # 模型增量 -> Blender 增量
    for k in range(len(b.pos)):
        bx, by, bz = b.pos[k]
        bx *= s
        by *= s
        bz *= s
        # 模型绕高度轴 +yaw == Blender 绕 Z 轴 -yaw
        nx = bx * ca + by * sa
        ny = -bx * sa + by * ca
        b.pos[k] = (nx + ox, ny + oy, bz + oz)
    return b


def emit(name, b, objs, weld=1e-4):
    b.weld(weld)
    ob = L.build(name, b, MAT, shade_up=0.24, shade_down=0.52,
                 light_k=0.14, shade_base=0.84)
    objs.append(ob)
    return ob


# ---------------------------------------------------------------- 地形
def build_terrain(x0, x1, z0, z1, step=1.0):
    """阶梯地形：每台一个平顶 + 台缘石立面 + 台脚土层。"""
    b = L.QB()
    xs = []
    x = x0
    while x < x1 - 1e-6:
        xs.append(x)
        x += step
    xs.append(x1)

    def band_col(y):
        if y < -0.4:
            return W.SOIL_D          # 河床
        if abs(y - 0.0) < 0.01:
            return W.SAND            # 河滩
        if abs(y - 0.72) < 0.01:
            return W.SAND_D          # 河滩台
        if abs(y - 3.15) < 0.01:
            return W.SOIL_L          # 梯田耕地
        if abs(y - 0.95) < 0.01:
            return W.GRASS           # 主聚落台
        if abs(y - 2.05) < 0.01:
            return W.GRASS_D         # 仪式台
        return W.GRASS_D

    for i in range(len(xs) - 1):
        xa, xb = xs[i], xs[i + 1]
        for (za, zb, y) in BANDS:
            za = max(za, z0)
            zb = min(zb, z1)
            if zb - za < 1e-6:
                continue
            col = band_col(y)
            p0 = b.v(xa, y, za)
            p1 = b.v(xb, y, za)
            p2 = b.v(xb, y, zb)
            p3 = b.v(xa, y, zb)
            b.quad(p0, p1, p2, p3, col)

    # 台缘立面（在每对相邻台地之间）
    for j in range(len(BANDS) - 1):
        z_edge = BANDS[j][1]
        if z_edge <= z0 or z_edge >= z1:
            continue
        ya = BANDS[j][2]
        yb = BANDS[j + 1][2]
        if abs(ya - yb) < 1e-6:
            continue
        hi = max(ya, yb)
        lo = min(ya, yb)
        # 河床两侧是湿土，其余台缘是石砌挡墙 + 土坎交替
        is_river = (lo < -0.4)
        for i in range(len(xs) - 1):
            xa, xb = xs[i], xs[i + 1]
            if is_river:
                base = W.SOIL_D
            elif i % 3 == 0:
                base = W.STONE_W
            elif i % 3 == 1:
                base = W.STONE
            else:
                base = W.STONE_W
            nrm_fwd = yb > ya          # 北面更高 -> 这条墙朝南
            p_lo_a = b.v(xa, lo, z_edge)
            p_lo_b = b.v(xb, lo, z_edge)
            p_hi_b = b.v(xb, hi, z_edge)
            p_hi_a = b.v(xa, hi, z_edge)
            if nrm_fwd:
                b.quad(p_lo_b, p_lo_a, p_hi_a, p_hi_b, base)
            else:
                b.quad(p_lo_a, p_lo_b, p_hi_b, p_hi_a, base)
            # 石挡墙顶部压顶（读作一道亮石沿）
            if (not is_river) and hi - lo > 0.55:
                dz = 0.18 if nrm_fwd else -0.18
                q0 = b.v(xa, hi + 0.01, z_edge)
                q1 = b.v(xb, hi + 0.01, z_edge)
                q2 = b.v(xb, hi + 0.01, z_edge + dz)
                q3 = b.v(xa, hi + 0.01, z_edge + dz)
                if nrm_fwd:
                    b.quad(q3, q2, q1, q0, W.STONE_L)
                else:
                    b.quad(q0, q1, q2, q3, W.STONE_L)

    # 台缘草沿（每级台地朝河一侧压一条更亮的草带，强化"层层台地"的读法）
    for j, (za2, zb2, y2) in enumerate(BANDS):
        if y2 < -0.4:
            continue
        za3 = max(za2, z0)
        zb3 = min(zb2, z1)
        if zb3 - za3 < 1e-6:
            continue
        for i in range(len(xs) - 1):
            xa = xs[i]
            xb = xs[i + 1]
            edge_z = za3 if (j > 0 and BANDS[j - 1][2] < y2) else (
                zb3 if (j + 1 < len(BANDS) and BANDS[j + 1][2] < y2) else None)
            if edge_z is None:
                continue
            dz = 0.34 if edge_z == za3 else -0.34
            col = W.GRASS_L if (i % 2) else W.GRASS
            p0 = b.v(xa, y2 + 0.012, edge_z)
            p1 = b.v(xb, y2 + 0.012, edge_z)
            p2 = b.v(xb, y2 + 0.012, edge_z + dz)
            p3 = b.v(xa, y2 + 0.012, edge_z + dz)
            if dz > 0:
                b.quad(p0, p1, p2, p3, col)
            else:
                b.quad(p3, p2, p1, p0, col)

    # 东西两端封边（避免看到地形是空壳）
    for (xa, xb, col) in ((x0, x0 + 0.5, W.SOIL_D), (x1 - 0.5, x1, W.SOIL_D)):
        for (za, zb, y) in BANDS:
            za = max(za, z0)
            zb = min(zb, z1)
            if zb - za < 1e-6:
                continue
            p0 = b.v(xa, -1.2, za)
            p1 = b.v(xb, -1.2, za)
            p2 = b.v(xb, y, zb)
            p3 = b.v(xa, y, zb)
            b.quad(p0, p1, p2, p3, col)
    return b


def build_river(x0, x1):
    """水面 + 河心浪花（水宽 = 河床宽 - 0.5，低于岸 0.36）"""
    b = L.QB()
    segs = int((x1 - x0) / 2.0)
    za, zb = -2.55, 2.55
    for i in range(segs):
        xa = x0 + (x1 - x0) * i / segs
        xb = x0 + (x1 - x0) * (i + 1) / segs
        col = W.WATER_D
        # 用薄板而不是单面：单面 quad 经 recalc 后可能朝下 -> 被背面剔除，
        # 结果玩家看到的是暗河床而不是水（v6 全景被读成"干河床"的真因）。
        b.qbox(xa, WATER_Y - 0.12, za, xb, WATER_Y, zb, col, top=W.WATER)
        # 河心亮条（顺流向的浅色水纹，稀疏）
        if i % 6 == 0:
            b.qbox(xa + 0.6, WATER_Y + 0.004, -0.42, xb - 0.5,
                   WATER_Y + 0.016, 0.30, W.FOAM, top=W.FOAM)
    # 河岸石砌护岸（两岸各一条，压住「河是一条沟」的观感）
    for z_edge in (-3.12, 3.12):
        for i in range(segs):
            xa = x0 + (x1 - x0) * i / segs
            xb = x0 + (x1 - x0) * (i + 1) / segs
            col = W.STONE_W if i % 2 else W.STONE_L
            b.qbox(xa, WATER_Y, z_edge, xb, 0.10, z_edge + 0.26,
                   col, top=W.STONE_L)
    return b


def main():
    global MAT
    bpy.ops.wm.read_factory_settings(use_empty=True)
    MAT = L.qmat('W2VCOL', rough=0.94)
    out = W.arg('--out', r'D:\游戏\建模\_work\w2\scene\v2.png')
    yaw = float(W.arg('--yaw', '38'))
    pitch = float(W.arg('--pitch', '31'))
    dist = float(W.arg('--dist', '1.55'))
    lens = float(W.arg('--lens', '60'))
    seed = int(W.arg('--seed', '20261022'))
    rng = random.Random(seed)
    objs = []

    X0, X1 = -26.0, 26.0
    Z0, Z1 = -22.0, 24.0

    emit('w2_terrain', build_terrain(X0, X1, Z0, Z1, 1.0), objs)
    emit('w2_river', build_river(X0, X1), objs)

    # ---------------------------------------------------------- 桥（跨河）
    b = W.b_bridge(random.Random(seed + 71))
    place(b, -2.0, -0.10, 0.0, 1.30, 0.0)
    emit('w2_bridge', b, objs)

    # ---------------------------------------------------------- 巨树（北岸第二台）
    b = W.b_tree_giant(random.Random(seed + 5))
    place(b, 3.6, h_of(13.0), 13.0, 1.05, 0.35)
    emit('w2_giant', b, objs)

    # ---------------------------------------------------------- 主聚落（北岸第一台 y=0.90）
    y1 = h_of(6.5)
    houses = [
        (W.b_hut_round, -6.4, 6.2, 0.0, 0.95),
        (W.b_hut_long, -1.2, 7.0, 1.55, 0.92),
        (W.b_hut_round, 4.2, 6.0, 0.0, 0.90),
        (W.b_shed, 9.6, 7.4, 0.9, 0.95),
        (W.b_hut_round, 13.4, 6.4, 2.2, 0.88),
        (W.b_hut_long, 17.6, 7.2, 0.4, 0.90),
    ]
    for i, (fn, hx, hz, hyaw, hs) in enumerate(houses):
        b = fn(random.Random(seed + 41 + i))
        place(b, hx, y1, hz, hs, hyaw)
        emit('w2_house_%d' % i, b, objs)

    # ---------------------------------------------------------- 仪式台地（北岸第二台 y=2.00）
    y2 = h_of(12.5)
    for i, (fn, hx, hz, hyaw, hs) in enumerate([
            (W.b_totem, 2.0, 13.4, 0.2, 0.95),
            (W.b_fire, 4.6, 13.0, 0.0, 0.92),
            (W.b_hut_round, -8.8, 13.2, 0.5, 0.86),
            (W.b_rack, 10.2, 13.6, 1.1, 0.90),
            (W.b_ladder, 12.4, 12.2, 0.6, 0.92),
    ]):
        b = fn(random.Random(seed + 141 + i))
        place(b, hx, y2, hz, hs, hyaw)
        emit('w2_rit_%d' % i, b, objs)

    # ---------------------------------------------------------- 梯田（北岸第三台 y=3.10）作物条带
    y3 = h_of(19.0)
    g = L.QB()
    for i in range(9):
        xa = -14.0 + i * 3.1
        xb = xa + 2.0
        for k in range(3):
            za = 16.6 + k * 2.3
            zb = za + 1.6
            col = W.GRASS_L if (i + k) % 2 else W.LEAF_B
            p0 = g.v(xa, y3 + 0.04, za)
            p1 = g.v(xb, y3 + 0.04, za)
            p2 = g.v(xb, y3 + 0.04, zb)
            p3 = g.v(xa, y3 + 0.04, zb)
            g.quad(p0, p1, p2, p3, col)
    emit('w2_crops', g, objs)

    # ---------------------------------------------------------- 篱笆（沿第一台后缘 z=10）
    yf = h_of(9.6)
    for i in range(7):
        b = W.b_fence(random.Random(seed + 131 + i))
        place(b, -10.0 + i * 3.4, yf, 9.7, 1.0, 0.0)
        emit('w2_fence_%d' % i, b, objs)
    b = W.b_fence_gate(random.Random(seed + 139))
    place(b, 15.6, yf, 9.7, 1.0, 0.0)
    emit('w2_gate', b, objs)

    # ---------------------------------------------------------- 瀑布（西端崖口）
    b = W.b_fall(random.Random(seed + 81))
    place(b, -19.5, 0.95, 5.2, 1.45, 1.5708)
    emit('w2_fall', b, objs)

    # ---------------------------------------------------------- 树群（分带：不压房子、不入河）
    slots = []
    for i in range(34):
        x = rng.uniform(-24, 24)
        z = rng.uniform(-20, 22)
        if -3.4 < z < 3.4:
            continue
        if 3.3 < z < 8.8 and -9.0 < x < 20.0:
            continue
        if 9.4 < z < 14.2 and -10.0 < x < 13.5:
            continue
        if 14.8 < z < 20.2 and -15.0 < x < 14.0:
            continue
        slots.append((x, z))
    for i, (x, z) in enumerate(slots):
        key = i % 6
        fn = [W.b_tree_broad, W.b_tree_conifer, W.b_tree_young,
              W.b_tree_broad, W.b_tree_young, W.b_tree_conifer][key]
        b = fn(random.Random(seed + 201 + i))
        s = 0.80 + rng.random() * 0.45
        place(b, x, h_of(z), z, s, rng.random() * TAU)
        emit('w2_tree_%d' % i, b, objs)

    # ---------------------------------------------------------- 灌木/草/蕨/碎石（大量铺地被）
    for i in range(64):
        x = rng.uniform(-24, 24)
        z = rng.uniform(-20, 22)
        if -3.3 < z < 3.3:
            continue
        if 3.3 < z < 8.8 and -9.0 < x < 20.0:
            continue
        if 9.4 < z < 14.2 and -10.0 < x < 13.5:
            continue
        y = h_of(z)
        kind = i % 5
        if kind == 0:
            b = W.b_shrub(random.Random(seed + 300 + i))
            s = 0.80 + rng.random() * 0.45
        elif kind == 1:
            b = W.b_fern(random.Random(seed + 400 + i))
            s = 0.85 + rng.random() * 0.45
        elif kind == 2:
            b = W.b_grass_tall(random.Random(seed + 500 + i))
            s = 0.80 + rng.random() * 0.55
        elif kind == 3:
            b = W.b_rock_a(random.Random(seed + 600 + i))
            s = 0.35 + rng.random() * 0.55
        else:
            b = W.b_grass(random.Random(seed + 700 + i))
            s = 0.85 + rng.random() * 0.55
        place(b, x, y, z, s, rng.random() * TAU)
        emit('w2_g%d' % i, b, objs)

    # ---------------------------------------------------------- 陶罐细节（屋边）
    for i, (px, pz) in enumerate([(-5.6, 7.4), (-6.9, 5.4), (5.0, 7.2),
                                  (3.4, 5.6), (10.4, 6.6), (14.2, 7.6)]):
        b = W.b_pot(random.Random(seed + 800 + i))
        place(b, px, h_of(pz), pz, 0.85 + rng.random() * 0.35,
              rng.random() * TAU)
        emit('w2_pot_%d' % i, b, objs)

    os.makedirs(os.path.dirname(out), exist_ok=True)
    L.preview(out, objs, res=(1400, 900), yaw=yaw, pitch=pitch, dist=dist,
              lens=lens, sun_energy=3.2, bg=(0.055, 0.072, 0.095))
    print('SCENE2_OK %s objects=%d' % (out, len(objs)))


if __name__ == '__main__':
    main()
