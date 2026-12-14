# -*- coding: utf-8 -*-
"""world2 试片：峡谷梯田部落的四件定调资产。
   1) terrace  梯田台地（弧形挡土墙 + 土层顶面 + 草沿）
   2) giant    地标巨树（板根 + 收分主干 + 三团叠冠）
   3) hut      圆形梯田屋（石基 + 夯土墙 + 弧面草顶 + 门洞）
   4) fall     瀑布（岩唇 + 水帘 + 潭 + 水花）
用法：blender -b -P pilot.py -- --preview
"""
import bpy
import bmesh
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import w2lib as L

TAU = math.pi * 2.0
hexc = L.hexc
sh = L.sh
mixcol = L.mixcol

# ---- 色板：峡谷梯田 · 唯美（低饱和、青绿对暖土、明度分层）----
SAND      = hexc('#D8C7A2')
SAND_D    = hexc('#B7A382')
SOIL      = hexc('#7A5C3E')
SOIL_D    = hexc('#5B422C')
SOIL_L    = hexc('#96734E')
GRASS     = hexc('#6E9256')
GRASS_D   = hexc('#4E6E42')
GRASS_L   = hexc('#8FB072')
STONE     = hexc('#8C8A93')
STONE_D   = hexc('#6B6975')
STONE_L   = hexc('#A9A7B0')
STONE_WARM= hexc('#9C8A78')
ROCK_RED  = hexc('#8E6B5A')
BARK      = hexc('#6B5340')
BARK_D    = hexc('#4C3A2C')
LEAF      = hexc('#5C8A4E')
LEAF_D    = hexc('#3E6B3C')
LEAF_L    = hexc('#7FA860')
THATCH    = hexc('#C0A467')
THATCH_D  = hexc('#9A8050')
CLAY      = hexc('#C08A66')
CLAY_D    = hexc('#9C6A4E')
WATER     = hexc('#7FB6C4')
WATER_D   = hexc('#4E8CA0')
FOAM      = hexc('#E6F0EE')
LIT       = hexc('#FFC177')
CLOTH     = hexc('#A87C6B')


# =====================================================================
def build_terrace(rng):
    """弧形梯田台地：外圈挡土墙 + 顶面土层 + 草沿 + 溢水口。"""
    b = L.QB()
    R = 6.0          # 半径
    H = 2.2          # 挡墙高
    segs = 14        # 弧段数（14 段读作弧，又不是圆）
    a0 = -1.15       # 起止角（弧度）
    a1 = 1.15

    top_ids = []
    bot_ids = []
    in_top = []
    in_bot = []
    for i in range(segs + 1):
        t = float(i) / segs
        a = a0 + (a1 - a0) * t
        # 外沿：半径随角度轻微起伏，读作"手工砌的"
        ro = R * (1.0 + 0.045 * math.sin(a * 3.1) + 0.02 * rng.random())
        xo = math.cos(a) * ro
        zo = math.sin(a) * ro
        # 内沿（台地进深 2.6 m）
        ri = ro - 2.6
        xi = math.cos(a) * ri
        zi = math.sin(a) * ri
        yo = H
        top_ids.append((b.v(xo, yo, zo), b.v(xi, yo, zi)))
        bot_ids.append((b.v(xo, 0.0, zo), b.v(xi, 0.0, zi)))

    # 顶面（土/草）
    for i in range(segs):
        o0, i0 = top_ids[i]
        o1, i1 = top_ids[i + 1]
        k = 0.96 + 0.08 * (i % 3) / 2.0
        b.quad(o0, o1, i1, i0, sh(GRASS, k))

    # 外挡土墙：分三段高度带做层理（读作夯土/石砌分层）
    bands = 3
    for i in range(segs):
        o0t, _ = top_ids[i]
        o1t, _ = top_ids[i + 1]
        o0b, _ = bot_ids[i]
        o1b, _ = bot_ids[i + 1]
        for bi in range(bands):
            t0 = float(bi) / bands
            t1 = float(bi + 1) / bands
            y0 = H * (1.0 - t1)
            y1 = H * (1.0 - t0)
            p0 = b.pos[o0b]
            p1 = b.pos[o1b]
            # 用插值生成带内两个新顶点，避免重复面
            def at(fr, base):
                return b.v(base[0], y0 if fr == 0 else y1, base[2])
            # 直接用已有上下顶点 + 新增中间环
            pass
        # 简化：整段三带用 4 个环做，放在下面统一处理
    # 用环带法重做外墙
    rings_y = [0.0, H * 0.42, H * 0.78, H]
    for bi in range(len(rings_y) - 1):
        y0 = rings_y[bi]
        y1 = rings_y[bi + 1]
        # 本带在坡面上的外扩，做出"收分"（下宽上窄）
        bulge0 = 0.10 * (1.0 - y0 / H)
        bulge1 = 0.10 * (1.0 - y1 / H)
        for i in range(segs):
            t0 = float(i) / segs
            t1 = float(i + 1) / segs
            a00 = a0 + (a1 - a0) * t0
            a01 = a0 + (a1 - a0) * t1
            ro0 = R * (1.0 + 0.045 * math.sin(a00 * 3.1))
            ro1 = R * (1.0 + 0.045 * math.sin(a01 * 3.1))
            p = []
            for (a_, ro_, yy, bm) in ((a00, ro0, y0, bulge0),
                                      (a01, ro1, y0, bulge1),
                                      (a01, ro1, y1, bulge1),
                                      (a00, ro0, y1, bulge0)):
                rr = ro_ + bm
                p.append(b.v(math.cos(a_) * rr, yy, math.sin(a_) * rr))
            base = STONE if bi == 1 else (STONE_D if bi == 0 else STONE_WARM)
            k = 0.93 + 0.10 * (i % 4) / 3.0
            b.quad(p[0], p[1], p[2], p[3], sh(base, k))

    # 内壁（土色，压暗，读作背光）
    for i in range(segs):
        _, it0 = top_ids[i]
        _, it1 = top_ids[i + 1]
        _, ib0 = bot_ids[i]
        _, ib1 = bot_ids[i + 1]
        b.quad(it1, it0, ib0, ib1, sh(SOIL_D, 0.72))

    # 两端封头
    for idx, flip in ((0, False), (segs, True)):
        o, ii = top_ids[idx]
        bo, bi2 = bot_ids[idx]
        if not flip:
            b.quad(bo, bi2, ii, o, sh(SOIL_D, 0.86))
        else:
            b.quad(bi2, bo, o, ii, sh(SOIL_D, 0.86))

    # 溢水口：顶面靠外沿的一道浅槽（压低顶面，不做出台的独立块）
    b.qbox(-0.55, H - 0.14, R * 0.30, 0.55, H + 0.005, R * 0.88,
           sh(SOIL_D, 0.85), top=sh(WATER, 0.92), bot=sh(SOIL_D, 0.7))

    b.weld()
    return b


def build_giant(rng):
    """地标巨树：板根 + 收分主干 + 多团叠冠 + 斜出大枝。"""
    b = L.QB()
    H = 15.0
    # 板根：8 条向外张开的低矮管
    for i in range(8):
        a = TAU * i / 8.0 + 0.25
        reach = 2.5 + 0.9 * rng.random()
        p0 = (math.cos(a) * 0.55, 0.15, math.sin(a) * 0.55)
        p1 = (math.cos(a) * reach * 0.55, 0.55, math.sin(a) * reach * 0.55)
        p2 = (math.cos(a) * reach, 0.06, math.sin(a) * reach)
        b.tube([p0, p1, p2], [0.52, 0.30, 0.10], sides=5, col=BARK_D)

    # 主干：6 段收分折线管
    pts = []
    radii = []
    for i in range(7):
        t = float(i) / 6.0
        pts.append((0.9 * math.sin(t * 2.0) * t, H * t,
                    0.7 * math.cos(t * 1.6) * t))
        radii.append(0.62 * (1.0 - t) ** 0.75 + 0.16)
    b.tube(pts, radii, sides=8, col=BARK)

    # 大枝：4 条从主干中段斜出
    for i in range(5):
        t = 0.42 + 0.10 * i
        y = H * t
        a = TAU * i / 5.0 + 0.6
        L_ = 3.6 + 0.8 * rng.random()
        p0 = (0.0, y, 0.0)
        p1 = (math.cos(a) * L_ * 0.5, y + 1.5, math.sin(a) * L_ * 0.5)
        p2 = (math.cos(a) * L_, y + 2.6, math.sin(a) * L_)
        b.tube([p0, p1, p2], [0.26, 0.17, 0.09], sides=5, col=BARK)

    # 冠：5 团棱面球互相咬合（不同半径/压扁/色档）
    lobes = [
        (0.0, H + 1.0, 0.0, 4.3, 0.72, LEAF),
        (2.6, H - 0.3, 1.2, 3.2, 0.66, LEAF_D),
        (-2.4, H - 0.5, -1.4, 3.0, 0.68, LEAF_L),
        (0.8, H + 2.4, -2.2, 2.7, 0.70, LEAF),
        (-1.2, H + 2.0, 2.4, 2.5, 0.72, LEAF_D),
    ]
    for (cx, cy, cz, r, sq, col) in lobes:
        b.sball((cx, cy, cz), r, rng, rings=6, segs=10, squash=sq, amp=0.20,
                col=col, col_top=sh(col, 1.18), col_bot=sh(col, 0.58))

    b.weld()
    return b


def build_hut(rng):
    """圆形梯田屋：石基 + 夯土圆墙 + 弧面草顶 + 门洞 + 烟囱。"""
    b = L.QB()
    R = 2.05
    WALL_H = 1.95
    segs = 12

    # 石基（略大于墙，露出一圈）
    b.lathe([(R * 1.10, 0.0), (R * 1.11, 0.22), (R * 1.02, 0.30)],
            segs=segs, col=STONE_D, rng=rng, noise=0.03, cap_bot=True,
            cap_top=False)

    # 圆墙（夯土，上下略收）
    b.lathe([(R * 0.98, 0.28), (R * 1.00, 0.9), (R * 0.96, 1.6),
             (R * 0.90, WALL_H)],
            segs=segs, col=CLAY, rng=rng, noise=0.015, cap_bot=False,
            cap_top=False)

    # 弧面草顶：用 lathe 做圆顶，再从顶部收一个尖
    prof = [
        (R * 1.26 + 0.42, WALL_H + 0.02),      # 出檐
        (R * 1.26, WALL_H + 0.30),
        (R * 1.05, WALL_H + 0.85),
        (R * 0.72, WALL_H + 1.34),
        (R * 0.34, WALL_H + 1.66),
        (0.06, WALL_H + 1.78),
    ]
    b.lathe(prof, segs=segs, col=THATCH, rng=rng, noise=0.05, cap_bot=True,
            cap_top=False)

    # 檐口一圈加厚（草束感），用一圈短管
    for j in range(segs):
        a = TAU * j / segs
        p0 = (math.cos(a) * (R * 1.26 + 0.40), WALL_H + 0.02,
              math.sin(a) * (R * 1.26 + 0.40))
        p1 = (math.cos(a) * (R * 1.26 + 0.30), WALL_H - 0.22,
              math.sin(a) * (R * 1.26 + 0.30))
        b.tube([p0, p1], [0.09, 0.13], sides=4, col=THATCH_D)

    # 门洞：一个内凹的深色方块 + 门框
    b.qbox(-0.42, 0.30, R * 0.80, 0.42, 1.42, R * 1.02, sh(SOIL_D, 0.5),
           top=sh(SOIL_D, 0.45))
    # 门框两侧立柱
    for sx in (-1, 1):
        b.qbox(sx * 0.44, 0.28, R * 0.88, sx * 0.54, 1.48, R * 1.04,
               BARK_D)
    # 门楣
    b.qbox(-0.56, 1.44, R * 0.88, 0.56, 1.58, R * 1.06, BARK)
    # 门内一点暖光
    b.qbox(-0.12, 0.34, R * 0.86, 0.12, 0.46, R * 0.90, LIT)

    # 顶上的烟囱（短粗管，斜出）
    b.tube([(0.0, WALL_H + 1.70, 0.0), (0.30, WALL_H + 2.15, 0.16),
            (0.44, WALL_H + 2.42, 0.24)],
           [0.16, 0.13, 0.12], sides=5, col=STONE_WARM)

    # 墙上一圈木箍（构造识别）
    b.lathe([(R * 1.01, 1.06), (R * 1.02, 1.16)], segs=segs, col=BARK,
            rng=rng, noise=0.01, cap_bot=False, cap_top=False)

    b.weld()
    return b


def build_fall(rng):
    """瀑布：崖壁岩唇 + 两级跌水 + 潭 + 水花 + 溢流渠。
    所有几何都在 y>=0 之上（水帘从 lichen 崖唇 2.3 m 落到潭面 0.30 m）。"""
    b = L.QB()
    W = 2.2
    LIP_Y = 2.30
    POOL_Y = 0.30

    # 崖壁（两层岩块，前缘外挑成岩唇）
    for i in range(5):
        t = (i + 0.5) / 5.0
        x = -W + 2 * W * t
        w = W / 5.0 * 0.98
        y0 = LIP_Y - 0.30
        b.qbox(x - w / 2, 0.0, -1.30, x + w / 2, y0, -0.30,
               STONE_D if i % 2 else ROCK_RED)
        # 岩唇外挑
        b.qbox(x - w / 2, y0, -0.42, x + w / 2, LIP_Y + 0.14, 0.10,
               STONE_WARM if i % 2 else STONE)

    # 水帘：从岩唇下沿垂到潭面，向外鼓（y 递降、z 递增）
    segs_x = 9
    rows = []
    steps = 4
    for ri in range(steps + 1):
        t = float(ri) / steps
        yy = LIP_Y - 0.10 - (LIP_Y - 0.10 - POOL_Y) * t
        # 抛物线外鼓：靠近底部鼓得更远
        zz = 0.06 + 0.62 * (t * t)
        rows.append((yy, zz, 0.055 + 0.05 * t))

    grid = {}
    for ri, (yy, zz, tt) in enumerate(rows):
        for j in range(segs_x + 1):
            t = float(j) / segs_x
            x = -W * 0.90 + 2 * W * 0.90 * t
            grid[(ri, j)] = (b.v(x, yy, zz + tt),
                             b.v(x, yy, zz - tt))
    for ri in range(len(rows) - 1):
        for j in range(segs_x):
            f0 = grid[(ri, j)]
            f1 = grid[(ri, j + 1)]
            g0 = grid[(ri + 1, j)]
            g1 = grid[(ri + 1, j + 1)]
            k = 1.10 - 0.06 * ri
            b.quad(f0[0], f1[0], g1[0], g0[0], sh(WATER, k))
            b.quad(g0[1], g1[1], f1[1], f0[1], sh(WATER_D, 0.95))

    # 潭：八边形浅盘（顶面略高于地面，读作水面）
    b.cone((0.0, 0.0, 0.0), 3.6, 3.2, 0.0, POOL_Y - 0.06, segs=8,
           col=STONE_D, rng=rng, noise=0.02, cap_bot=True, cap_top=False)
    b.cone((0.0, 0.0, 0.0), 3.2, 3.0, POOL_Y - 0.08, POOL_Y, segs=8,
           col=WATER, rng=rng, noise=0.01, cap_bot=False, cap_top=True)

    # 水花：底部三团压扁雾团（贴着水面）
    for (cx, cz, r) in [(-0.95, 0.55, 0.42), (0.05, 0.72, 0.55),
                        (1.0, 0.55, 0.38)]:
        b.sball((cx, POOL_Y + 0.10, cz), r, rng, rings=4, segs=8,
                squash=0.50, amp=0.26, col=FOAM, col_top=FOAM,
                col_bot=sh(FOAM, 0.80))

    # 潭边石
    for i in range(8):
        a = TAU * i / 8.0 + 0.35
        r = 3.05 + 0.55 * rng.random()
        b.sball((math.cos(a) * r, 0.12, math.sin(a) * r),
                0.36 + 0.18 * rng.random(), rng, rings=4, segs=7,
                squash=0.60, amp=0.30, col=STONE_WARM)

    # 出水口：潭边一道向外的短渠
    b.qbox(2.6, POOL_Y - 0.10, -0.45, 4.6, POOL_Y - 0.02, 0.05, STONE)
    b.qbox(2.6, POOL_Y - 0.04, -0.38, 4.6, POOL_Y, 0.0, WATER)

    b.weld()
    return b


# =====================================================================
BUILDERS = [
    ("w2_terrace", build_terrace),
    ("w2_giant", build_giant),
    ("w2_hut", build_hut),
    ("w2_fall", build_fall),
]


def arg(flag, default=""):
    if flag in sys.argv:
        i = sys.argv.index(flag)
        if i + 1 < len(sys.argv):
            return sys.argv[i + 1]
    return default


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    out_png = arg("--out", r"D:\游戏\建模\_work\w2\pilot")
    only = arg("--only", "")
    seed = int(arg("--seed", "1"))

    objs = []
    for idx, (name, fn) in enumerate(BUILDERS):
        if only and only not in name:
            continue
        rng = random.Random(seed + idx * 101)
        b = fn(rng)
        m = L.qmat("W2VCOL", rough=0.94)
        ob = L.build(name, b, m)
        objs.append((name, ob))

    os.makedirs(out_png, exist_ok=True)
    for name, ob in objs:
        for o in bpy.data.objects:
            if o.type == 'MESH':
                o.hide_render = (o is not ob)
        L.preview(os.path.join(out_png, name + ".png"), [ob], res=(760, 760))
    print("PILOT_OK n=%d" % len(objs))


if __name__ == '__main__':
    main()