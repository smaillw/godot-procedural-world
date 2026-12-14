# -*- coding: utf-8 -*-
"""world2 场景装配：峡谷梯田部落一角（用 build_w2 的资产，验证"世界读法"）

用法：blender -b -P scene_w2.py -- --out <png> [--yaw 40] [--pitch 34] [--dist 1.5]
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


def place(b, dx, dy, dz, s=1.0, yaw=0.0):
    """把 QB 平移到 (dx,dy,dz)、绕 y 轴转 yaw、等比缩 s。"""
    ca, sa = math.cos(yaw), math.sin(yaw)
    for k in range(len(b.pos)):
        p = b.pos[k]
        x = p[0] * s
        y = p[1] * s
        z = p[2] * s
        b.pos[k] = (x * ca - z * sa + dx, y + dy, x * sa + z * ca + dz)
    return b


def emit(name, b, objs, weld=1e-4):
    b.weld(weld)
    ob = L.build(name, b, MAT, shade_up=0.26, shade_down=0.50,
                 light_k=0.15, shade_base=0.82)
    objs.append(ob)
    return ob


def main():
    global MAT
    bpy.ops.wm.read_factory_settings(use_empty=True)
    MAT = L.qmat('W2VCOL', rough=0.94)
    out = W.arg('--out', r'D:\游戏\建模\_work\w2\scene\w2_scene.png')
    yaw = float(W.arg('--yaw', '40'))
    pitch = float(W.arg('--pitch', '34'))
    dist = float(W.arg('--dist', '1.45'))
    lens = float(W.arg('--lens', '58'))
    seed = int(W.arg('--seed', '20261022'))
    rng = random.Random(seed)
    objs = []

    # -------------------------------------------------- 谷底与河
    g = L.QB()
    segs = 22
    lz, rz = [], []
    for i in range(segs + 1):
        t = float(i) / segs
        x = -20 + 40 * t
        cz = 2.4 * math.sin(t * 2.1 + 0.4) - 0.6
        w = 2.5 * (0.86 + 0.22 * math.sin(t * 3.7))
        lz.append((x, cz - w))
        rz.append((x, cz + w))

    # 两岸草地：从沙岸外沿一直铺到远处（不覆盖河道）
    for (arr, side, col) in ((lz, -1, W.GRASS_D), (rz, +1, W.GRASS)):
        for i in range(segs):
            p0, p1 = arr[i], arr[i + 1]
            z_in0 = p0[1] + side * 1.15
            z_in1 = p1[1] + side * 1.15
            z_out0 = p0[1] + side * (1.15 + 16.0)
            z_out1 = p1[1] + side * (1.15 + 16.0)
            a = g.v(p0[0], 0.06, z_in0)
            bq = g.v(p1[0], 0.06, z_in1)
            c = g.v(p1[0], 0.30, z_out1)
            d = g.v(p0[0], 0.30, z_out0)
            g.quad(a, bq, c, d, col if i % 2 else L.sh(col, 0.95))
            # 侧封边（河岸切面，读作土坎）
            a2 = g.v(p0[0], -0.30, z_in0)
            b2 = g.v(p1[0], -0.30, z_in1)
            if side > 0:
                g.quad(a, bq, b2, a2, W.SOIL_D)
            else:
                g.quad(bq, a, a2, b2, W.SOIL_D)

    # 湿沙岸 + 水面
    for i in range(segs):
        for (arr, side, col) in ((lz, -1, W.SAND_D), (rz, +1, W.SAND)):
            p0, p1 = arr[i], arr[i + 1]
            a = g.v(p0[0], 0.0, p0[1])
            bq = g.v(p1[0], 0.0, p1[1])
            c = g.v(p1[0], 0.06, p1[1] + side * 1.15)
            d = g.v(p0[0], 0.06, p0[1] + side * 1.15)
            if side > 0:
                g.quad(a, bq, c, d, col)
            else:
                g.quad(bq, a, d, c, col)
        a = g.v(lz[i][0], -0.04, lz[i][1])
        bq = g.v(lz[i + 1][0], -0.04, lz[i + 1][1])
        c = g.v(rz[i + 1][0], -0.04, rz[i + 1][1])
        d = g.v(rz[i][0], -0.04, rz[i][1])
        g.quad(a, bq, c, d, W.WATER if i % 2 else W.WATER_L)
        # 河底
        a2 = g.v(lz[i][0], -0.34, lz[i][1])
        b2 = g.v(lz[i + 1][0], -0.34, lz[i + 1][1])
        c2 = g.v(rz[i + 1][0], -0.34, rz[i + 1][1])
        d2 = g.v(rz[i][0], -0.34, rz[i][1])
        g.quad(d2, c2, b2, a2, W.SOIL_D)

    emit('w2_ground', g, objs)

    # -------------------------------------------------- 三叠梯田（右岸）
    terraces = [
        # (x, z, y, scale, yaw)
        (-1.5, 6.4, 0.02, 0.92, -0.55),
        (5.2, 5.6, 1.32, 0.98, -0.30),
        (11.6, 4.2, 2.62, 0.90, -0.10),
    ]
    for i, (tx, tz, ty, ts, tyaw) in enumerate(terraces):
        b = W._terrace(random.Random(seed + 31 + i), R=5.4, H=1.9,
                       segs=14, depth=2.8)
        place(b, tx, ty, tz, ts, tyaw)
        emit('w2_terr_%d' % i, b, objs)

    # -------------------------------------------------- 巨树 + 房屋
    b = W.b_tree_giant(random.Random(seed + 5))
    place(b, 7.0, 1.34 + 1.9, 5.4, 0.72, 0.3)
    emit('w2_giant', b, objs)

    house_slots = [
        (-2.2, 0.04 + 1.9, 7.6, 0.94, 0.2),
        (1.6, 0.04 + 1.9, 8.8, 0.88, -0.5),
        (4.0, 1.34 + 1.9, 7.0, 0.92, 1.1),
        (8.2, 1.34 + 1.9, 8.4, 0.86, -0.2),
        (12.8, 2.64 + 1.9, 5.6, 0.90, 0.6),
    ]
    for i, (hx, hy, hz, hs, hyaw) in enumerate(house_slots):
        fn = W.b_hut_round if i % 2 == 0 else W.b_hut_long
        b = fn(random.Random(seed + 41 + i))
        place(b, hx, hy, hz, hs, hyaw)
        emit('w2_house_%d' % i, b, objs)

    # -------------------------------------------------- 长屋 + 储物棚
    b = W.b_hut_long(random.Random(seed + 61))
    place(b, 9.5, 1.34 + 1.9, 2.0, 0.98, 0.05)
    emit('w2_longhouse', b, objs)
    b = W.b_shed(random.Random(seed + 62))
    place(b, 4.6, 1.34 + 1.9, 2.2, 0.95, 0.7)
    emit('w2_shed', b, objs)

    # -------------------------------------------------- 跨河小桥
    b = W.b_bridge(random.Random(seed + 71))
    place(b, -3.0, 0.36, -0.4, 1.0, 0.0)
    emit('w2_bridge', b, objs)

    # -------------------------------------------------- 瀑布（左岸崖上）
    b = W.b_fall(random.Random(seed + 81))
    place(b, -10.5, 1.35, -7.5, 0.85, 0.5)
    emit('w2_fall', b, objs)

    # -------------------------------------------------- 树群
    tree_slots = []
    for i in range(16):
        a = rng.random() * TAU
        r = 7.0 + rng.random() * 13.0
        x = math.cos(a) * r
        z = math.sin(a) * r * 0.85 - 2.0
        # 避开房子/河
        if abs(z - 7.0) < 4.5 and -4 < x < 15:
            continue
        if abs(z + 0.6) < 3.2:
            continue
        tree_slots.append((x, z))
    for i, (x, z) in enumerate(tree_slots):
        key = i % 5
        fn = [W.b_tree_broad, W.b_tree_conifer, W.b_tree_young,
              W.b_tree_broad, W.b_tree_young][key]
        b = fn(random.Random(seed + 101 + i))
        s = 0.75 + rng.random() * 0.45
        place(b, x, 0.02, z, s, rng.random() * TAU)
        emit('w2_tree_%d' % i, b, objs)

    # -------------------------------------------------- 篱笆（沿台地前沿）
    for i, (fx, fz, fy, fyaw) in enumerate([
            (-3.6, 11.2, 0.05, 0.06),
            (0.4, 11.6, 0.05, 0.10),
            (4.2, 10.6, 1.36, 0.06),
    ]):
        b = W.b_fence(random.Random(seed + 131 + i))
        place(b, fx, fy, fz, 0.98, fyaw)
        emit('w2_fence_%d' % i, b, objs)

    # -------------------------------------------------- 图腾 + 篝火 + 晾架
    b = W.b_totem(random.Random(seed + 141))
    place(b, 6.6, 1.36, 6.6, 0.92, 0.4)
    emit('w2_totem', b, objs)
    b = W.b_fire(random.Random(seed + 142))
    place(b, 3.0, 1.36, 5.4, 0.95, 0.0)
    emit('w2_fire', b, objs)
    b = W.b_rack(random.Random(seed + 143))
    place(b, 10.0, 1.36, 7.2, 0.92, 0.9)
    emit('w2_rack', b, objs)
    b = W.b_ladder(random.Random(seed + 144))
    place(b, 1.2, 1.36, 5.0, 0.9, 1.2)
    emit('w2_ladder', b, objs)

    # -------------------------------------------------- 灌木 / 草 / 蕨 / 碎石
    for i in range(30):
        x = rng.uniform(-15, 18)
        z = rng.uniform(-12, 14)
        if abs(z + 0.6) < 3.0:
            continue
        if abs(z - 6.5) < 5.0 and -4 < x < 15:
            continue
        kind = i % 4
        if kind == 0:
            b = W.b_shrub(random.Random(seed + 200 + i))
            s = 0.85 + rng.random() * 0.35
        elif kind == 1:
            b = W.b_fern(random.Random(seed + 300 + i))
            s = 0.9 + rng.random() * 0.4
        elif kind == 2:
            b = W.b_grass_tall(random.Random(seed + 400 + i))
            s = 0.85 + rng.random() * 0.5
        else:
            b = W.b_grass(random.Random(seed + 500 + i))
            s = 0.9 + rng.random() * 0.6
        place(b, x, 0.02, z, s, rng.random() * TAU)
        emit('w2_v%d' % i, b, objs)

    for i in range(22):
        x = rng.uniform(-16, 19)
        z = rng.uniform(-13, 15)
        if abs(z + 0.6) < 1.9:
            x += 6.0
        b = [W.b_rock_a, W.b_rock_b, W.b_rock_c][i % 3](
            random.Random(seed + 600 + i))
        s = 0.5 + rng.random() * 0.8
        place(b, x, 0.02, z, s, rng.random() * TAU)
        emit('w2_r%d' % i, b, objs)

    # -------------------------------------------------- 陶罐（细节）
    for i in range(6):
        b = W.b_pot(random.Random(seed + 700 + i))
        place(b, rng.uniform(-3, 12), 1.36, rng.uniform(3.0, 9.0),
              0.8 + rng.random() * 0.4, rng.random() * TAU)
        emit('w2_pot_%d' % i, b, objs)

    os.makedirs(os.path.dirname(out), exist_ok=True)
    L.preview(out, objs, res=(1280, 860), yaw=yaw, pitch=pitch, dist=dist,
              lens=lens, sun_energy=3.1, bg=(0.055, 0.070, 0.090))
    print('SCENE_OK %s objects=%d' % (out, len(objs)))


if __name__ == '__main__':
    main()
