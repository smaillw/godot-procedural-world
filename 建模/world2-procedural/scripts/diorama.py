# -*- coding: utf-8 -*-
"""world2 场景小样：峡谷梯田部落一角（4 件定调资产 + 河床 + 叠层台地）
目的：验证「柔和多面体」在同一画面里是否读得出层次，而不是单件好看。
用法：blender -b -P diorama.py -- [--out <png>] [--yaw 38] [--pitch 30] [--dist 1.9]
"""
import bpy
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import w2lib as L
import pilot as P

TAU = math.pi * 2.0


def build_river(b, rng, y, half_w, x0, x1, segs=16):
    """河床：一条略带弯曲的浅水带（水面 + 两侧湿沙岸）。"""
    prev = None
    for i in range(segs + 1):
        t = float(i) / segs
        x = x0 + (x1 - x0) * t
        cz = 1.8 * math.sin(t * 2.6) + 0.6 * math.sin(t * 7.0)
        w = half_w * (0.85 + 0.30 * math.sin(t * 4.2))
        cur = []
        # 三段：外岸 | 水面 | 外岸
        for (off, dy, col) in ((-w * 1.9, 0.34, P.SAND_D),
                               (-w, 0.10, P.SAND),
                               (w, 0.10, P.SAND),
                               (w * 1.9, 0.34, P.SAND_D)):
            cur.append(b.v(x, y + dy, cz + off))
        # 水面
        cur.append(b.v(x, y + 0.02, cz - w * 0.98))
        cur.append(b.v(x, y + 0.02, cz + w * 0.98))
        if prev is not None:
            # 左岸
            b.quad(prev[0], cur[0], cur[1], prev[1], P.SAND_D)
            b.quad(prev[1], cur[1], cur[2], prev[2], P.SAND)
            # 水面
            b.quad(prev[4], cur[4], cur[5], prev[5], P.WATER)
            # 右岸
            b.quad(prev[2], cur[2], cur[3], prev[3], P.SAND)
            b.quad(prev[3], cur[3], cur[0], prev[0], P.SAND_D)
        prev = cur


def build_bank(b, rng, y, side, width, x0, x1, segs=10, col=P.GRASS):
    """岸边草坡：向河倾的斜坡面。side=+1 在 +z 侧，-1 在 -z 侧。"""
    prev = None
    for i in range(segs + 1):
        t = float(i) / segs
        x = x0 + (x1 - x0) * t
        cz = 1.8 * math.sin(t * 2.6) + 0.6 * math.sin(t * 7.0)
        z0 = cz + side * 1.6
        z1 = cz + side * (1.6 + width)
        cur = (b.v(x, y + 0.10, z0), b.v(x, y + 0.10 + width * 0.42, z1))
        if prev is not None:
            if side > 0:
                b.quad(prev[0], cur[0], cur[1], prev[1],
                       col if (i % 2) else L.sh(col, 0.94))
            else:
                b.quad(prev[1], cur[1], cur[0], prev[0],
                       col if (i % 2) else L.sh(col, 0.94))
        prev = cur


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    out = P.arg("--out", r"D:\游戏\建模\_work\w2\diorama\w2_diorama.png")
    yaw = float(P.arg("--yaw", "38"))
    pitch = float(P.arg("--pitch", "30"))
    dist = float(P.arg("--dist", "1.65"))
    seed = int(P.arg("--seed", "1"))

    mats = L.qmat("W2VCOL", rough=0.94)
    objs = []

    # ---- 大地面（河床 + 两岸）----
    g = L.QB()
    rng = random.Random(seed)
    build_river(g, rng, 0.0, 2.4, -16.0, 16.0, segs=18)
    build_bank(g, rng, 0.0, +1, 5.5, -16.0, 16.0, segs=18, col=P.GRASS)
    build_bank(g, rng, 0.0, -1, 9.0, -16.0, 16.0, segs=18, col=P.GRASS_D)
    g.weld()
    objs.append(L.build("w2_ground", g, mats))

    # ---- 三个梯田台地（沿河右岸叠上去）----
    for i, (tx, tz, hy) in enumerate([(2.5, 5.2, 0.42), (7.0, 4.0, 1.55),
                                      (11.5, 2.6, 2.75)]):
        t = P.build_terrace(random.Random(seed + 11 + i))
        # 手工平移：直接改顶点
        for k in range(len(t.pos)):
            p = t.pos[k]
            t.pos[k] = (p[0] + tx, p[1] + hy, p[2] + tz)
        objs.append(L.build("w2_terrace_%d" % i, t, mats))

    # ---- 巨树（地标，立在第二级台地上）----
    gt = P.build_giant(random.Random(seed + 3))
    # 缩到 0.62 并落到台面
    for k in range(len(gt.pos)):
        p = gt.pos[k]
        gt.pos[k] = (p[0] * 0.62 + 7.0, p[1] * 0.62 + 1.70, p[2] * 0.62 + 4.0)
    objs.append(L.build("w2_giant", gt, mats))

    # ---- 两间屋（第一级 + 第二级台地）----
    for i, (hx, hz, hy, sc) in enumerate([(2.0, 6.6, 0.44, 0.92),
                                          (6.6, 6.4, 1.57, 0.88)]):
        h = P.build_hut(random.Random(seed + 21 + i))
        for k in range(len(h.pos)):
            p = h.pos[k]
            h.pos[k] = (p[0] * sc + hx, p[1] * sc + hy, p[2] * sc + hz)
        objs.append(L.build("w2_hut_%d" % i, h, mats))

    # ---- 瀑布（河对岸的崖上）----
    f = P.build_fall(random.Random(seed + 5))
    for k in range(len(f.pos)):
        p = f.pos[k]
        f.pos[k] = (p[0] * 0.9 - 6.5, p[1] * 0.9 + 1.30, p[2] * 0.9 - 5.5)
    objs.append(L.build("w2_fall", f, mats))

    # ---- 碎石与灌木（打破空地）----
    for i in range(26):
        a = rng.random() * TAU
        r = 3.0 + rng.random() * 11.0
        x = math.cos(a) * r
        z = math.sin(a) * r - 1.0
        yy = 0.10 if abs(z) < 3.4 else 0.35
        rr = 0.18 + rng.random() * 0.34
        gb = L.QB()
        gb.sball((x, yy + rr * 0.35, z), rr, rng, rings=4, segs=7,
                 squash=0.66, amp=0.30,
                 col=P.STONE_WARM if i % 3 else P.STONE_D)
        objs.append(L.build("w2_rock_%d" % i, gb, mats))

    os.makedirs(os.path.dirname(out), exist_ok=True)
    L.preview(out, objs, res=(1180, 860), yaw=yaw, pitch=pitch, dist=dist,
              lens=56.0, sun_energy=3.0, bg=(0.055, 0.068, 0.088))
    print("DIORAMA_OK %s" % out)


main()
