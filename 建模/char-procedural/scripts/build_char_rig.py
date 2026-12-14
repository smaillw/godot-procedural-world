# -*- coding: utf-8 -*-
"""build_char_rig.py — V4 方块组：硬绑骨架（权重 1.0）+ 换面材质上衣 + 独立披风骨

做四件事：
  1. 用 V4 尺寸表重建 4 件几何，但每个方块记下顶点区间 → 一个方块一根骨、权重 1.0；
  2. 建骨架（人 8 骨 / 坐骑 9 骨 / 草食·肉食各 8 骨），骨盆与躯干、兽腿与兽身都做 6 cm 隐藏插接，
     转动时不会露缝；导出带骨骼 + 行走动作的 GLB 到正式目录（不覆盖现有 8 件）；
  3. 上衣 = 躯干 6 个面换第二个材质（零三角、零穿模）；披风 = 独立网格 + 独立骨；
  4. 站立 + 行走（12 帧循环，关键帧 1/5/9/13）实机渲染，输出 2.4 px 描边，并做连通性/穿插数值自检。

用法：
  blender --background --factory-startup --python-exit-code 1 \
    --python build_char_rig.py -- [--only human,mount] [--no-render]
"""
import math
import os
import random
import sys
from contextlib import contextmanager

import bpy
from mathutils import Quaternion, Vector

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


RIG_DIR = r"D:\游戏\建模\godot\assets\char_cute"          # 正式目录，只写新文件名
SHOT = r"D:\游戏\_shots\char_cute\rig_v5_anim"
RAW = os.path.join(SHOT, "raw")
ONLY = [s.strip() for s in arg("--only", "").split(",") if s.strip()]
NO_RENDER = "--no-render" in ARGS
for d in (RIG_DIR, SHOT, RAW):
    os.makedirs(d, exist_ok=True)


def sh(c, k):
    return tuple(min(1.0, x * k) for x in c)


def _mix(a, b, t):
    """线性插值两个 RGB 元组（顶点色是线性空间的三元组）。"""
    return (a[0] + (b[0] - a[0]) * t,
            a[1] + (b[1] - a[1]) * t,
            a[2] + (b[2] - a[2]) * t)


def _smooth01(x):
    x = max(0.0, min(1.0, x))
    return x * x * (3.0 - 2.0 * x)


# V5 可爱风色板：皮肤更浅更暖、动物是暖棕/银灰 + 奶油腹，低饱和但仍能靠色相区分。
C_SKIN = Q.hexc("#E9B88F")
C_SKIN_D = Q.hexc("#C9946C")
C_HAIR = Q.hexc("#6E4C36")
C_HAIR_L = Q.hexc("#8A6646")
C_TUNIC = Q.hexc("#4F7A63")
C_TUNIC_D = Q.hexc("#3A5C4A")
C_CREAM = Q.hexc("#EBD9B4")
C_SHORTS = Q.hexc("#6E5440")
C_SHORTS_D = Q.hexc("#54402F")
C_CAPE = Q.hexc("#7A4B3C")
C_EYE = Q.hexc("#2A1F18")
C_EYE_W = Q.hexc("#F7F2E6")
C_SHINE = Q.hexc("#FFFFFF")
C_BLUSH = Q.hexc("#DE8E7B")
C_HOOF = Q.hexc("#4F3A2B")
C_NOSE = Q.hexc("#3A2A22")
C_ANTLER = Q.hexc("#D6C49E")
C_SNOUT = Q.hexc("#C98F86")
C_DEER = Q.hexc("#B98A5E")
C_DEER_D = sh(C_DEER, 0.88)
C_BOAR = Q.hexc("#7B5A3E")
C_BOAR_D = sh(C_BOAR, 0.88)
C_WOLF = Q.hexc("#8A8D94")
C_WOLF_D = sh(C_WOLF, 0.88)


# ══════════════════════════════════════════════════════════════════
# 几何：保持与 build_char_block.py 完全一致的方块，但按骨记顶点/面区间
# ══════════════════════════════════════════════════════════════════
def cube(b, x0, y0, z0, x1, y1, z1, col):
    P = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
         (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
    I = [b.v(*p) for p in P]
    b.quad(I[0], I[3], I[2], I[1], sh(col, 0.86))
    b.quad(I[4], I[5], I[6], I[7], sh(col, 1.04))
    b.quad(I[0], I[1], I[5], I[4], sh(col, 0.90))
    b.quad(I[3], I[7], I[6], I[2], sh(col, 1.10))
    b.quad(I[0], I[4], I[7], I[3], sh(col, 0.96))
    b.quad(I[1], I[2], I[6], I[5], sh(col, 1.00))


class PartQB(Q.QB):
    """在 QB 上按骨名记录顶点区间与面区间。"""

    def __init__(self):
        super().__init__()
        self.g = {}
        self.f = {}

    @contextmanager
    def part(self, bone, ftag=None):
        v0, f0 = len(self.pos), len(self.q)
        yield
        self.g.setdefault(bone, []).extend(range(v0, len(self.pos)))
        self.f.setdefault(ftag or bone, []).extend(range(f0, len(self.q)))


# ══════════════════════════════════════════════════════════════════
# 圆润扫掠（可爱风）：沿折线扫 N 棱变径管。V5 的所有体块都用它，
# 面数仍是全 quad，导出/绑骨与 V4 方块完全同一套管线。
# ══════════════════════════════════════════════════════════════════
_CH_LIGHT = (-0.72, 0.22, -0.66)


def _dir3(p):
    L = math.sqrt(p[0] * p[0] + p[1] * p[1] + p[2] * p[2]) or 1e-9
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
        tan.append(_dir3(d))
    out = []
    for t in tan:
        dot = t[0] * ref[0] + t[1] * ref[1] + t[2] * ref[2]
        u = [ref[k] - t[k] * dot for k in range(3)]
        if u[0] * u[0] + u[1] * u[1] + u[2] * u[2] < 1e-8:
            alt = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
            dot = t[0] * alt[0] + t[1] * alt[1] + t[2] * alt[2]
            u = [alt[k] - t[k] * dot for k in range(3)]
        u = _dir3(u)
        v = (t[1] * u[2] - t[2] * u[1], t[2] * u[0] - t[0] * u[2],
             t[0] * u[1] - t[1] * u[0])
        out.append((u, v))
    return out


def _cap_ring(b, row, col, seg, flip=False, k=0.94):
    idx = list(range(seg))
    while len(idx) > 4:
        q = idx[:4]
        if flip:
            b.quad(row[q[3]], row[q[2]], row[q[1]], row[q[0]], sh(col, k))
        else:
            b.quad(row[q[0]], row[q[1]], row[q[2]], row[q[3]], sh(col, k))
        idx = [idx[3]] + idx[4:] + [idx[0]]
    q = idx
    if flip:
        b.quad(row[q[3]], row[q[2]], row[q[1]], row[q[0]], sh(col, k))
    else:
        b.quad(row[q[0]], row[q[1]], row[q[2]], row[q[3]], sh(col, k))


def tube(b, pts, radii, col, seg=8, cols=None, top=None, bot=None,
         ref=(0.0, 0.0, 1.0), rot=0.0, cap0=False, cap1=False,
         cap0_col=None, cap1_col=None, cap_k=0.94):
    """沿折线扫 N 棱变径管；radii[i]=(r_u,r_v) 或标量。

    竖直肢体 ref=(0,0,1)：u=前后、v=左右；沿 +Z 的躯干 ref=(0,1,0)：u=上下、v=左右。
    """
    frames = _frames(pts, ref)
    rows = []
    for i, p in enumerate(pts):
        u, v = frames[i]
        r = radii[i]
        ru, rv = (r, r) if isinstance(r, (int, float)) else (r[0], r[1])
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
        c = cols[i] if cols and i < len(cols) else col
        for k in range(seg):
            j = (k + 1) % seg
            a = math.tau * (k + 0.5) / seg + rot
            ca, sa = math.cos(a), math.sin(a)
            nx = u[0] * ca + v[0] * sa
            ny = u[1] * ca + v[1] * sa
            nz = u[2] * ca + v[2] * sa
            nl = math.sqrt(nx * nx + ny * ny + nz * nz) or 1e-9
            n = (nx / nl, ny / nl, nz / nl)
            # 上下分色改平滑过渡（P0-3）：旧写法按 n[1] > 0.52 硬切，八棱管
            # 相邻两列突然跳色，远看像上半身"洗掉色"。现在按法线仰角 smoothstep
            # 混向 top/bot，侧面仍保留底色，过渡带落在肩背与腹侧。
            # 起点 0.20：八棱管侧面那列（n[1]≈0.38）只混到 ~18%，
            # 再宽会在胸口糊出一条灰"围嘴"。
            cc = c
            if top is not None and n[1] > 0.20:
                cc = _mix(c, top, _smooth01((n[1] - 0.20) / 0.72))
            elif bot is not None and n[1] < -0.20:
                cc = _mix(c, bot, _smooth01((-n[1] - 0.20) / 0.72))
            d = n[0] * _CH_LIGHT[0] + n[1] * _CH_LIGHT[1] + n[2] * _CH_LIGHT[2]
            # 烘焙明暗只做轻微起伏：游戏里还有真实日光+环境光，
            # 摆幅大（旧 0.62~1.26）会把大头脸画成花斑，像掉色
            b.quad(lo[k], lo[j], hi[j], hi[k], sh(cc, 0.97 + 0.18 * d))
    if cap0:
        _cap_ring(b, rows[0], cap0_col or col, seg, True, cap_k)
    if cap1:
        _cap_ring(b, rows[-1], cap1_col or col, seg, False, cap_k)


def disc_z(b, x, y, z0, z1, rh, rw, col, seg=8, k=0.96):
    """朝 +Z 的扁圆片（鼻头、腮红等）。"""
    tube(b, [(x, y, z0), (x, y, z1)], [(rh, rw), (rh * 0.90, rw * 0.90)],
         col, seg=seg, ref=(0.0, 1.0, 0.0), rot=0.0, cap1=True, cap_k=k)


def eye_ball(b, s, x, y, z, dx, dz, r):
    """朝「前外」的立体大眼：眼白 + 大瞳孔 + 白高光。

    瞳孔占 0.74r、眼白只露一圈细边（旧版 0.5r 瞳孔 + 0.86r 眼白，
    正面读成两片白胶布/护目镜）。高光落在瞳孔左上角。
    """
    L = math.sqrt(dx * dx + dz * dz) or 1e-9
    ux, uz = s * dx / L, dz / L
    rx = s * x
    # 扁眼圈：白底只外凸 8%r、瞳孔居中偏大 —— 立体圆柱从 3/4 会露一大片白墙
    tube(b, [(rx, y, z), (rx + ux * r * 0.08, y, z + uz * r * 0.08)],
         [(r, r * 0.96), (r * 0.98, r * 0.95)], C_EYE_W, seg=8,
         ref=(0.0, 1.0, 0.0), cap1=True, cap_k=1.0)
    tube(b, [(rx + ux * r * 0.06, y, z + uz * r * 0.06),
             (rx + ux * r * 0.16, y, z + uz * r * 0.16)],
         [(r * 0.86, r * 0.82), (r * 0.82, r * 0.78)], C_EYE, seg=8,
         ref=(0.0, 1.0, 0.0), cap1=True, cap_k=1.0)
    b.plate(rx + ux * r * 0.18 - s * r * 0.24, y + r * 0.32,
            z + uz * r * 0.18, r * 0.24, r * 0.24,
            (ux * 0.9, 0.25, uz * 0.9), C_SHINE)


def eye_patch(b, s, x, y, z, nx, nz, r):
    """动物用扁圆眼贴：深色圆片只从颅面探出 1 cm + 左上角白高光。

    动物头是沿 +Z 的管，眼睛长在「前侧颊面」；用立体眼白会把整块白露在脸上
    （像贴了张白胶布），贴片式深色眼在低模+远视角下反而更像概念稿。
    """
    L = math.sqrt(nx * nx + nz * nz) or 1e-9
    ux, uz = s * nx / L, nz / L
    rx = s * x
    tube(b, [(rx, y, z), (rx + ux * 0.018, y, z + uz * 0.018)],
         [(r, r * 0.94), (r * 0.92, r * 0.88)], C_EYE, seg=8,
         ref=(0.0, 1.0, 0.0), cap1=True, cap_k=1.0)
    b.plate(rx + ux * 0.025 - s * r * 0.26, y + r * 0.34,
            z + uz * 0.025, r * 0.32, r * 0.32,
            (ux, 0.18, uz), C_SHINE)


def boxy(b, pts, halfs, col, seg=4, ref=(0.0, 1.0, 0.0), cap0=True, cap1=True):
    radii = [(hh * 1.41421356, hw * 1.41421356) for (hh, hw) in halfs]
    tube(b, pts, radii, col, seg=seg, ref=ref, rot=math.pi * 0.25,
         cap0=cap0, cap1=cap1)


def _quad_legs(b, specs, col_a, col_b, hoof_col, seg=6, cap1=True):
    """四足共用腿（specs=(x,z,y_hip,y_knee,r0,r1)）。

    Q 版腿要"直、胖、短"：只做从上到下的微锥度 + 一圈深色蹄，不做
    写实的膝/飞节转折 —— 上一版收膝 0.76 实测读成关节鼓包，返工。
    每条腿仍是一根独立连通的管（与躯干只相交、不共点），creature.gd
    按「连通分量」拆腿不受影响；蹄底严格落在 y=0。
    """
    for (x, z, y_hip, y_knee, r0, r1) in specs:
        tube(b, [(x, y_hip, z),
                 (x, y_knee + (y_hip - y_knee) * 0.45, z + 0.008),
                 (x, y_knee, z + 0.006),
                 (x, y_knee * 0.60, z + 0.002),
                 (x, 0.058, z + 0.006),
                 (x, 0.028, z + 0.012),
                 (x, 0.0, z + 0.014)],
             [(r0, r0),
              (r0 * 1.04, r0 * 1.04),
              (r0 * 0.90, r0 * 0.90),
              (r1 * 0.98, r1 * 0.98),
              (r1 * 0.92, r1 * 0.92),
              (r1 * 1.18, r1 * 1.10),
              (r1 * 1.12, r1 * 1.04)],
             col_a, seg=seg,
             cols=[col_a, col_a, col_a, col_a, hoof_col, hoof_col],
             ref=(1.0, 0.0, 0.0), cap0=True, cap1=cap1,
             cap1_col=sh(hoof_col, 0.92))


def shade_animal(b, leg_x, leg_top=0.30, ground=0.30):
    """面级烘焙 AO（P0-2）：脚部向上渐亮 + 两腿内侧/腹底压暗。

    顶点色是逐面写死的，所以这里直接遍历四边形：取四个顶点的重心
    （b.pos 存 Blender 坐标 (x,-z,y)，建模坐标 = (px, pz, -py)），乘一个遮蔽系数。
    低模动物原来只有上下两档颜色，脚下一圈没有暗部 → 四只脚像粘在身上的圆柱，
    落地重量读不出来；两条腿之间的内侧面不压暗也会糊成一整片。
    必须在 scale_b() 之前调用：阈值用的是 1.0 建模单位下的参数。
    """
    lo_x = max(1e-6, leg_x * 0.62)
    for i in range(len(b.q)):
        a, bb, c, d, col = b.q[i]
        ps = (b.pos[a], b.pos[bb], b.pos[c], b.pos[d])
        by = (ps[0][2] + ps[1][2] + ps[2][2] + ps[3][2]) * 0.25   # 高度
        bx = (ps[0][0] + ps[1][0] + ps[2][0] + ps[3][0]) * 0.25   # 左右
        f = 1.0
        if by < ground:
            # 贴地 0.80 → 抬到 ground 渐亮回 1.0
            f *= 0.80 + 0.20 * _smooth01(by / ground)
        if by < leg_top and abs(bx) < lo_x:
            # 两腿内侧：越贴中线越暗
            f *= 0.86 + 0.14 * (abs(bx) / lo_x)
        if f != 1.0:
            b.q[i] = (a, bb, c, d, tuple(min(1.0, v * f) for v in col))


def _hash01(x, y, z):
    """确定性的 0..1 哈希：同一个面每次构建都得到同一结果（斑点不会跳来跳去）。"""
    s = math.sin(x * 127.1 + y * 311.7 + z * 74.7) * 43758.5453
    return s - math.floor(s)


def patch_faces(b, i0, i1, col, lift=0.0018, inset=0.58, pick=None):
    """把 [i0,i1) 内满足 pick 的四边形缩进复制成一块新色块（面片贴花）。

    用途：鹿的背部斑点。复制体与原面同向，先朝面心缩进 inset（0.58 → 面积约
    剩 1/3），再沿法线抬 1.8 mm —— 相邻两个面都被选中时，缩进让它们彼此留出
    毛色缝，读成一粒粒斑点而不是一整块白鞍；贴在弧面上也不会翘边/埋进去。
    面片是独立连通块，但都在高处、不贴地，不会被 creature.gd 数成腿。
    """
    for i in range(i0, i1):
        a, bb, c, d, _ = b.q[i]
        pa, pb, pc, pd = b.pos[a], b.pos[bb], b.pos[c], b.pos[d]
        e1 = (pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2])
        e2 = (pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2])
        nx = e1[1] * e2[2] - e1[2] * e2[1]
        ny = e1[2] * e2[0] - e1[0] * e2[2]
        nz = e1[0] * e2[1] - e1[1] * e2[0]
        L = math.sqrt(nx * nx + ny * ny + nz * nz) or 1e-9
        nx, ny, nz = nx / L, ny / L, nz / L
        # Blender 坐标 (x,-z,y) → 建模坐标 (x, y, -z)
        cx = (pa[0] + pb[0] + pc[0] + pd[0]) * 0.25
        cy = (pa[1] + pb[1] + pc[1] + pd[1]) * 0.25
        cz = (pa[2] + pb[2] + pc[2] + pd[2]) * 0.25
        mx, my, mz = cx, cz, -cy
        mnx, mny, mnz = nx, nz, -ny
        if pick is not None and not pick(mx, my, mz, mnx, mny, mnz):
            continue
        # 贴花沿用原面的烘焙明暗，避免"一块亮斑浮在阴影里"
        dsh = mnx * _CH_LIGHT[0] + mny * _CH_LIGHT[1] + mnz * _CH_LIGHT[2]
        cc = sh(col, 0.97 + 0.18 * dsh)
        # 注意：b.v() 收的是**建模坐标**并自己转 Blender，不能把 b.pos 里的
        # Blender 坐标直接喂回去（会把旋转做两遍，顶点飞到模型外面）。
        j = []
        for p in (pa, pb, pc, pd):
            px, py, pz = p[0], p[2], -p[1]          # 建模坐标
            j.append(b.v(mx + (px - mx) * inset + mnx * lift,
                         my + (py - my) * inset + mny * lift,
                         mz + (pz - mz) * inset + mnz * lift))
        b.quad(j[0], j[1], j[2], j[3], cc)


def scale_b(b, k):
    b.pos = [(x * k, y * k, z * k) for (x, y, z) in b.pos]


# ══════════════════════════════════════════════════════════════════
# 人形（V5 团子比例：2.85 头身、大眼腮红、圆耳短发）
# ══════════════════════════════════════════════════════════════════
HEAD_PROFILE = [
    (0.00, 0.42, 0.46),
    (0.12, 0.76, 0.79),
    (0.30, 0.95, 0.97),
    (0.55, 1.00, 1.00),
    (0.80, 0.83, 0.85),
    (0.92, 0.58, 0.60),
    (1.00, 0.16, 0.17),
]
# H=总高；head_h=下巴到头顶；head_w/head_d=头半宽/半深
HUMAN_P = dict(H=1.58, head_h=0.555, head_w=0.258, head_d=0.214,
               hip=0.505, shoulder=0.985,
               tw=(0.160, 0.185, 0.192, 0.180),
               td=(0.138, 0.164, 0.156, 0.140),
               leg_x=0.093, foot_x=0.117, leg_r=(0.082, 0.068, 0.055),
               arm_x=0.215, arm_r=(0.056, 0.049), hand_y=0.560)


def _head_radius(P, t):
    for i in range(len(HEAD_PROFILE) - 1):
        t0, d0, w0 = HEAD_PROFILE[i]
        t1, d1, w1 = HEAD_PROFILE[i + 1]
        if t0 <= t <= t1:
            k = (t - t0) / (t1 - t0) if t1 > t0 else 0.0
            return (P["head_d"] * (d0 + (d1 - d0) * k),
                    P["head_w"] * (w0 + (w1 - w0) * k))
    return (P["head_d"] * 0.16, P["head_w"] * 0.17)


# 发际线（相对头高的 t）：0 正前 → 3 正后；前三列齐平 = 平刘海
_HAIR_T0 = (0.56, 0.53, 0.44, 0.28, 0.44, 0.53)


def hair_shell(b, P, chin, hh, col, layers=5):
    seg = 6
    rows = []
    for i in range(layers):
        f = i / float(layers - 1)
        row = []
        for k in range(seg):
            t = _HAIR_T0[k] + (1.025 - _HAIR_T0[k]) * (f ** 0.85)
            rd, rw = _head_radius(P, min(t, 0.995))
            pad = 0.008 + 0.010 * (f ** 0.6)
            a = math.tau * k / seg
            row.append(b.v(math.sin(a) * (rw + pad), chin + t * hh,
                           math.cos(a) * (rd + pad) + 0.006))
        rows.append(row)
    for i in range(layers - 1):
        f = i / float(layers - 2)
        c = sh(col, 0.96 + 0.18 * f)
        for k in range(seg):
            j = (k + 1) % seg
            b.quad(rows[i][k], rows[i][j], rows[i + 1][j], rows[i + 1][k], c)
    _cap_ring(b, rows[-1], sh(col, 0.98), seg, False, 1.0)


def geo_human(dressed=False):
    P = HUMAN_P
    hh = P["head_h"]
    chin = P["H"] - hh
    hd, hw = P["head_d"], P["head_w"]
    hip, sh_y = P["hip"], P["shoulder"]
    b = PartQB()

    # ── 躯干（腰→肚→胸→肩，八棱微鼓肚）
    with b.part("spine", "torso"):
        ys = [hip - 0.02, hip + (sh_y - hip) * 0.36,
              hip + (sh_y - hip) * 0.70, sh_y]
        tube(b, [(0.0, y, 0.0) for y in ys], list(zip(P["td"], P["tw"])),
             C_SKIN, seg=8, ref=(0.0, 0.0, 1.0),
             top=sh(C_SKIN, 1.04), bot=sh(C_SKIN, 0.90))
        # 脖子挂脊柱：转头时头在脖子上转，不牵着脖子走
        tube(b, [(0.0, sh_y - 0.05, 0.0), (0.0, chin + 0.03, 0.004)],
             [(0.072, 0.078), (0.064, 0.070)], C_SKIN, seg=6,
             ref=(0.0, 0.0, 1.0), top=sh(C_SKIN, 1.02), bot=sh(C_SKIN, 0.90))

    # ── 头：下巴窄、颅顶收圆；大眼 + 腮红 + 圆耳 + 短发 + 呆毛
    with b.part("head"):
        pts, rads = [], []
        for (t, df, wf) in HEAD_PROFILE:
            pts.append((0.0, chin + t * hh, 0.004))
            rads.append((hd * df, hw * wf))
        tube(b, pts, rads, C_SKIN, seg=6, ref=(0.0, 0.0, 1.0),
             top=sh(C_SKIN, 1.05), bot=sh(C_SKIN, 0.88))
        eye_t = 0.34
        eye_y = chin + eye_t * hh
        eye_f = _head_radius(P, eye_t)[0]
        for s in (-1.0, 1.0):
            eye_ball(b, s, hw * 0.38, eye_y, eye_f * 0.92, 0.45, 1.0,
                     hh * 0.105)
        # 腮红：按该高度、该 x 的椭圆面求 z —— 原来固定在中心深度，会浮在颊外像贴了根粉条
        bd, bw = _head_radius(P, 0.27)
        for s in (-1.0, 1.0):
            bx = hw * 0.62
            bz = bd * math.sqrt(max(0.0, 1.0 - (bx / bw) ** 2)) - 0.004
            b.plate(s * bx, eye_y - hh * 0.10, bz,
                    hh * 0.075, hh * 0.040, (0.0, 0.0, 1.0), C_BLUSH)
        # 嘴
        m_y = chin + 0.165 * hh
        m_f = _head_radius(P, 0.165)[0]
        b.plate(0.0, m_y, m_f + 0.010, hh * 0.080, 0.014,
                (0.0, 0.0, 1.0), sh(C_EYE, 1.10))
        # 圆耳
        for s in (-1.0, 1.0):
            tube(b, [(s * hw * 0.92, eye_y - hh * 0.02, -0.004),
                     (s * (hw * 0.92 + 0.040), eye_y - hh * 0.01, -0.012)],
                 [(0.046, 0.032), (0.032, 0.024)], C_SKIN, seg=4,
                 ref=(0.0, 0.0, 1.0), cap1=True)
        hair_shell(b, P, chin, hh, C_HAIR)
        # 呆毛（一小撮，破掉圆头的完美对称）
        tube(b, [(0.0, chin + hh * 0.99, 0.02),
                 (0.0, chin + hh * 1.07, 0.055),
                 (0.012, chin + hh * 1.09, 0.105)],
             [(0.026, 0.026), (0.018, 0.018), (0.004, 0.004)],
             C_HAIR_L, seg=4, ref=(0.0, 0.0, 1.0), cap1=True)

    # ── 手臂：肩→肘→腕 + 娃娃手；穿衣时加上臂短袖
    for s, sfx in ((1.0, "L"), (-1.0, "R")):
        sx = s * P["arm_x"]
        r0, r1 = P["arm_r"]
        wr_y = P["hand_y"] + 0.055
        with b.part("arm_" + sfx):
            tube(b, [(sx, sh_y - 0.020, 0.0),
                     (sx + s * 0.034, sh_y - 0.190, 0.012),
                     (sx + s * 0.060, wr_y, 0.030)],
                 [(r0, r0 * 0.96), (r1, r1 * 0.96), (r1 * 0.88, r1 * 0.90)],
                 C_SKIN, seg=6, ref=(0.0, 0.0, 1.0),
                 top=sh(C_SKIN, 1.03), bot=sh(C_SKIN, 0.88))
            wx = sx + s * 0.060
            tube(b, [(wx, wr_y, 0.030),
                     (wx + s * 0.008, P["hand_y"] - 0.060, 0.042)],
                 [(r1 * 0.90, r1 * 1.02), (r1 * 0.82, r1 * 1.10)],
                 C_SKIN, seg=4, ref=(0.0, 0.0, 1.0),
                 top=sh(C_SKIN, 1.02), bot=sh(C_SKIN, 0.90), cap1=True,
                 cap1_col=sh(C_SKIN_D, 0.98))
            if dressed:
                # 短袖：袖口顶从肩线下方起，收进上衣肩部，别在肩头翘出一块"肩章"
                tube(b, [(sx, sh_y - 0.040, 0.0),
                         (sx + s * 0.020, sh_y - 0.142, 0.010)],
                     [(r0 + 0.004, r0 + 0.003), (r0 + 0.011, r0 + 0.009)],
                     C_TUNIC, seg=6, ref=(0.0, 0.0, 1.0),
                     top=sh(C_TUNIC, 1.10), bot=sh(C_TUNIC, 0.86),
                     cap0=True, cap0_col=sh(C_TUNIC, 0.92))

    # ── 腿：髋→膝→踝 + 方头小鞋（鞋底严格 y=0）
    for s, sfx in ((1.0, "L"), (-1.0, "R")):
        x0 = s * P["leg_x"]
        x1 = s * P["foot_x"]
        r0, r1, r2 = P["leg_r"]
        with b.part("leg_" + sfx):
            tube(b, [(x0, hip + 0.035, 0.0),
                     (x0 * 1.02, hip * 0.60, 0.016),
                     (x1, hip * 0.22, 0.006),
                     (x1, 0.062, 0.0)],
                 [(r0, r0), (r1, r1), (r2 * 1.05, r2 * 1.05),
                  (r2 * 0.92, r2 * 0.92)],
                 C_SKIN, seg=6, ref=(0.0, 0.0, 1.0),
                 top=sh(C_SKIN, 1.02), bot=sh(C_SKIN, 0.84))
            boxy(b, [(x1, 0.048, -0.066), (x1, 0.040, 0.018),
                     (x1, 0.030, 0.132)],
                 [(0.048, 0.068), (0.040, 0.080), (0.030, 0.064)],
                 C_SHORTS_D, seg=4, ref=(0.0, 1.0, 0.0), cap0=True, cap1=True)

    # ── 短裤（腰带 + 裤身 + 两条裤口）挂骨盆
    with b.part("hips"):
        waist = hip + (sh_y - hip) * 0.26
        wd = P["td"][1] + 0.020
        ww = P["tw"][1] + 0.020
        tube(b, [(0.0, waist, 0.0), (0.0, waist + 0.050, 0.0)],
             [(wd + 0.007, ww + 0.007), (wd + 0.003, ww + 0.003)], C_SHORTS_D,
             seg=8, ref=(0.0, 0.0, 1.0),
             top=sh(C_SHORTS_D, 1.14), bot=sh(C_SHORTS_D, 0.88))
        tube(b, [(0.0, waist + 0.004, 0.0),
                 (0.0, hip + 0.040, 0.0),
                 (0.0, hip - 0.022, 0.0)],
             [(wd + 0.002, ww + 0.002),
              (wd + 0.008, ww + 0.008),
              (wd - 0.012, ww - 0.016)], C_SHORTS,
             seg=8, ref=(0.0, 0.0, 1.0),
             top=sh(C_SHORTS, 1.10), bot=sh(C_SHORTS, 0.82))
        for s in (-1.0, 1.0):
            x = s * P["leg_x"]
            r0 = P["leg_r"][0]
            tube(b, [(x, hip - 0.048, 0.0), (x, hip - 0.012, 0.0)],
                 [(r0 + 0.017, r0 + 0.017), (r0 + 0.015, r0 + 0.015)],
                 C_SHORTS_D, seg=6, ref=(0.0, 0.0, 1.0),
                 top=sh(C_SHORTS_D, 1.10), bot=sh(C_SHORTS_D, 0.94))

    # ── 上衣（只给 dressed）：罩住躯干 + 奶油领口，下摆压过裤腰
    if dressed:
        with b.part("spine"):
            tube(b, [(0.0, hip + 0.015, 0.0),
                     (0.0, hip + (sh_y - hip) * 0.36, 0.0),
                     (0.0, sh_y - 0.018, 0.0)],
                 [(P["td"][0] + 0.048, P["tw"][0] + 0.045),
                  (P["td"][1] + 0.028, P["tw"][1] + 0.028),
                  (P["td"][2] + 0.014, P["tw"][2] + 0.016)],
                 C_TUNIC, seg=8, ref=(0.0, 0.0, 1.0),
                 top=sh(C_TUNIC, 1.08), bot=sh(C_TUNIC, 0.88),
                 cap0=True, cap1=True, cap0_col=sh(C_TUNIC_D, 0.90))
            tube(b, [(0.0, sh_y - 0.020, 0.0), (0.0, sh_y + 0.020, 0.0)],
                 [(0.090, 0.096), (0.078, 0.084)], C_CREAM, seg=6,
                 ref=(0.0, 0.0, 1.0), top=sh(C_CREAM, 1.02))

    # ── 披风：独立网格 + 独立骨（后摆薄片）
    cape = None
    if dressed:
        cape = PartQB()
        with cape.part("cape"):
            tube(cape, [(0.0, sh_y - 0.030, -0.168),
                        (0.0, hip - 0.020, -0.190),
                        (0.0, hip - 0.130, -0.215)],
                 [(0.136, 0.022), (0.143, 0.020), (0.112, 0.016)],
                 C_CAPE, seg=4, ref=(1.0, 0.0, 0.0),
                 top=sh(C_CAPE, 1.18), bot=sh(C_CAPE, 0.84),
                 cap0=True, cap1=True)
    return b, cape


# ══════════════════════════════════════════════════════════════════
# 动物（静态网格，由 creature.gd 自己拆 4 条腿；概念稿比例 + 1.3~1.5 放大到玩法尺寸）
#   鹿：暖棕 + 奶油腹 + 长耳 + 小鹿角；野猪：矮壮 + 粉鼻 + 獠牙；
#   狼：银灰 + 奶油胸吻 + 尖耳 + 大尾。三者的剪影第一眼就能分开。
# ══════════════════════════════════════════════════════════════════
def geo_deer():
    b = PartQB()
    fur, fur_d = C_DEER, C_DEER_D
    _quad_legs(b, [(-0.082, 0.170, 0.300, 0.150, 0.058, 0.048),
                   (0.082, 0.170, 0.300, 0.150, 0.058, 0.048),
                   (-0.084, -0.150, 0.295, 0.148, 0.056, 0.046),
                   (0.084, -0.150, 0.295, 0.148, 0.056, 0.046)],
               fur_d, fur, C_HOOF, seg=6)
    torso0 = len(b.q)
    # 躯干 = 一颗顺滑的蛋：背线单拱无肩胛隆起/鞍部凹陷（写实体块在 Q 版
    # 上读成驼背塌腰，返工），只是 chest 微深、臀部圆收。
    tube(b, [(0.0, 0.380, -0.350), (0.0, 0.392, -0.170),
             (0.0, 0.400, 0.010), (0.0, 0.404, 0.130),
             (0.0, 0.396, 0.205)],
         [(0.150, 0.156), (0.162, 0.180), (0.164, 0.178),
          (0.158, 0.172), (0.128, 0.142)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         # 后盖整面奶油 = 鹿的臀白块（比贴一块薄片干净：盖面本来就是平的）
         top=fur_d, bot=C_CREAM, cap0=True, cap0_col=C_CREAM, cap1=True)
    torso1 = len(b.q)
    # ── P1 皮肤：背部奶油斑点
    # 复制躯干背面的四边形、沿法线抬 1.8 mm 改奶油色：形状与原面完全一致，
    # 所以贴着背脊弧面走（水平薄片实测会翘边或埋进去）。面片都在高处、不贴地，
    # 不会被 creature.gd 按连通性数成第五条腿。
    patch_faces(b, torso0, torso1, C_CREAM, inset=0.52,
                pick=lambda mx, my, mz, nx, ny, nz:
                    ny > 0.30 and -0.30 < mz < 0.16 and _hash01(mx, my, mz) < 0.72)
    tube(b, [(0.0, 0.440, 0.190), (0.0, 0.485, 0.270)],
         [(0.120, 0.132), (0.112, 0.124)],
         fur, seg=6, ref=(0.0, 1.0, 0.0), top=fur_d, bot=C_CREAM)
    # 头：比概念稿略收小，前脸留出一截奶油吻部 → 一眼是鹿不是豚
    tube(b, [(0.0, 0.490, 0.250), (0.0, 0.525, 0.360),
             (0.0, 0.512, 0.440)],
         [(0.115, 0.125), (0.148, 0.158), (0.125, 0.135)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=C_CREAM, cap0=True, cap1=True)
    # 奶油吻部（短而细，给两只前视眼让位）+ 深色鼻头
    tube(b, [(0.0, 0.498, 0.410), (0.0, 0.490, 0.530)],
         [(0.062, 0.070), (0.040, 0.046)], C_CREAM, seg=6,
         ref=(0.0, 1.0, 0.0), cap1=True)
    disc_z(b, 0.0, 0.490, 0.528, 0.544, 0.018, 0.022, C_NOSE, seg=6)
    # 长耳（短而宽、大幅外撇 → 鹿耳，不是兔耳）+ 内耳奶油条
    for s in (-1.0, 1.0):
        tube(b, [(s * 0.062, 0.635, 0.330), (s * 0.135, 0.700, 0.320),
                 (s * 0.195, 0.742, 0.300)],
             [(0.034, 0.064), (0.027, 0.052), (0.009, 0.016)],
             fur_d, seg=6, ref=(0.0, 0.0, 1.0), cap1=True)
        tube(b, [(s * 0.086, 0.672, 0.354), (s * 0.140, 0.704, 0.342),
                 (s * 0.180, 0.730, 0.320)],
             [(0.011, 0.032), (0.010, 0.026), (0.004, 0.009)],
             C_CREAM, seg=6, ref=(0.0, 0.0, 1.0), cap1=True)
    # 前视眼贴 + 腮红：两只眼都要进 3/4 机位画面
    for s in (-1.0, 1.0):
        eye_patch(b, s, 0.102, 0.582, 0.446, 0.35, 1.0, 0.042)
        b.plate(s * 0.118, 0.505, 0.438, 0.042, 0.022,
                (s * 0.55, 0.0, 1.0), C_BLUSH)
    # 小鹿角：两耳之间、高过耳尖并向外分叉，剪影里才读得出「有角」
    for s in (-1.0, 1.0):
        tube(b, [(s * 0.040, 0.658, 0.352), (s * 0.072, 0.742, 0.366),
                 (s * 0.104, 0.800, 0.386)],
             [(0.020, 0.020), (0.015, 0.015), (0.007, 0.007)],
             C_ANTLER, seg=4, ref=(0.0, 0.0, 1.0), cap1=True)
        tube(b, [(s * 0.072, 0.742, 0.366), (s * 0.052, 0.794, 0.394)],
             [(0.012, 0.012), (0.005, 0.005)], C_ANTLER, seg=4,
             ref=(0.0, 0.0, 1.0), cap1=True)
    # 奶油短尾（臀团后移了 2 cm，尾巴相应加长一截才露出来）
    tube(b, [(0.0, 0.430, -0.300), (0.0, 0.410, -0.405)],
         [(0.062, 0.058), (0.026, 0.024)], C_CREAM, seg=6,
         ref=(1.0, 0.0, 0.0), cap1=True)
    # ── P1 皮肤：背部奶油斑点 + 臀白块已在躯干上处理（见上面的 patch_faces / cap0_col）
    shade_animal(b, 0.083)
    scale_b(b, 1.42)
    return b


def geo_boar():
    b = PartQB()
    fur, fur_d = C_BOAR, C_BOAR_D
    _quad_legs(b, [(-0.150, 0.240, 0.360, 0.190, 0.076, 0.060),
                   (0.150, 0.240, 0.360, 0.190, 0.076, 0.060),
                   (-0.155, -0.255, 0.350, 0.188, 0.073, 0.058),
                   (0.155, -0.255, 0.350, 0.188, 0.073, 0.058)],
               fur_d, fur, C_HOOF, seg=6)
    # 大圆桶身：一颗顺滑的胖桶，中段最粗、圆头圆尾，无写实体块
    tube(b, [(0.0, 0.470, -0.430), (0.0, 0.486, -0.240),
             (0.0, 0.490, 0.010), (0.0, 0.500, 0.170),
             (0.0, 0.488, 0.272)],
         [(0.168, 0.172), (0.248, 0.256), (0.242, 0.248),
          (0.236, 0.242), (0.180, 0.190)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=sh(fur, 1.16), cap0=True, cap1=True)
    # 头：宽颊、低垂，和肩糊成一块（野猪没有脖子）
    tube(b, [(0.0, 0.405, 0.240), (0.0, 0.425, 0.420),
             (0.0, 0.400, 0.560), (0.0, 0.360, 0.625)],
         [(0.180, 0.190), (0.224, 0.232), (0.186, 0.194), (0.120, 0.128)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=sh(fur, 1.16), cap0=True, cap1=True)
    # 粉鼻盘 + 两个鼻孔
    tube(b, [(0.0, 0.355, 0.600), (0.0, 0.350, 0.690)],
         [(0.096, 0.106), (0.086, 0.094)], C_SNOUT, seg=6,
         ref=(0.0, 1.0, 0.0), cap1=True, cap1_col=sh(C_SNOUT, 0.92))
    for s in (-1.0, 1.0):
        b.plate(s * 0.032, 0.350, 0.694, 0.026, 0.036,
                (0.0, 0.0, 1.0), sh(C_NOSE, 1.10))
    # 上翘小獠牙（从吻部两侧探出来，别埋在粉鼻里）
    for s in (-1.0, 1.0):
        tube(b, [(s * 0.100, 0.300, 0.640), (s * 0.108, 0.362, 0.652),
                 (s * 0.096, 0.418, 0.632)],
             [(0.018, 0.014), (0.014, 0.011), (0.006, 0.005)],
             C_CREAM, seg=4, ref=(0.0, 0.0, 1.0), cap1=True)
    # 耷拉三角耳：野猪头很宽（半宽 0.23），耳朵必须探出到 x≈0.30 才不会被头吞掉；
    # ref 用 +Y 让 u=竖直 —— 否则耳朵成一片横刀，侧看只剩一条黑线
    for s in (-1.0, 1.0):
        tube(b, [(s * 0.125, 0.528, 0.348), (s * 0.215, 0.598, 0.330),
                 (s * 0.302, 0.578, 0.312)],
             [(0.055, 0.030), (0.048, 0.026), (0.012, 0.009)],
             fur_d, seg=4, ref=(0.0, 1.0, 0.0), cap0=True, cap1=True)
    # 眼贴 + 腮红（贴在前侧颊面，别飘在轮廓外）
    for s in (-1.0, 1.0):
        eye_patch(b, s, 0.192, 0.470, 0.520, 1.0, 0.85, 0.038)
        b.plate(s * 0.200, 0.398, 0.512, 0.044, 0.023,
                (s * 0.45, 0.0, 1.0), C_BLUSH)
    # 卷尾（臀团后缘在 z=-0.430，尾根前移一点保证埋进臀团）
    tube(b, [(0.0, 0.490, -0.440), (0.0, 0.535, -0.540),
             (0.0, 0.600, -0.585), (0.0, 0.655, -0.560)],
         [(0.022, 0.022), (0.020, 0.020), (0.016, 0.016), (0.008, 0.008)],
         fur_d, seg=4, ref=(1.0, 0.0, 0.0), cap1=True)
    # ── P1 皮肤：背脊一条窄的深色鬃毛带
    # 扁管压在脊柱上，中心取各圈背顶（y_c + r_u）往下埋 1.8 cm、竖向半径
    # 2.4~3.0 cm → 只露 6~12 mm 的深色脊棱；控制点与躯干圈同 z、同斜率跟随。
    tube(b, [(0.0, 0.620, -0.430), (0.0, 0.716, -0.240),
             (0.0, 0.714, 0.010), (0.0, 0.718, 0.170),
             (0.0, 0.671, 0.240)],
         [(0.024, 0.048), (0.030, 0.056), (0.030, 0.054),
          (0.030, 0.048), (0.016, 0.030)],
         sh(fur_d, 0.70), seg=6, ref=(0.0, 1.0, 0.0),
         cap0=True, cap1=True, cap_k=0.90)
    shade_animal(b, 0.153, leg_top=0.34)
    scale_b(b, 1.30)
    return b


def geo_wolf():
    b = PartQB()
    fur, fur_d = C_WOLF, C_WOLF_D
    cream = Q.hexc("#E7E0CF")
    _quad_legs(b, [(-0.080, 0.155, 0.280, 0.145, 0.058, 0.049),
                   (0.080, 0.155, 0.280, 0.145, 0.058, 0.049),
                   (-0.082, -0.150, 0.275, 0.143, 0.056, 0.047),
                   (0.082, -0.150, 0.275, 0.143, 0.056, 0.047)],
               fur_d, fur, sh(fur_d, 0.72), seg=6)
    # 躯干 = 顺滑单拱（无写实体块），前盖奶油 = 胸口围兜
    tube(b, [(0.0, 0.372, -0.335), (0.0, 0.386, -0.160),
             (0.0, 0.392, 0.030), (0.0, 0.398, 0.130),
             (0.0, 0.386, 0.200)],
         [(0.148, 0.154), (0.172, 0.190), (0.168, 0.182),
          (0.160, 0.172), (0.124, 0.138)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=cream, cap0=True, cap1=True, cap1_col=cream)
    # 短颈 + 圆头（前脸留出吻部；脖子收细，别在下巴下面露出一块板）
    tube(b, [(0.0, 0.440, 0.170), (0.0, 0.500, 0.250)],
         [(0.108, 0.118), (0.104, 0.114)],
         fur, seg=6, ref=(0.0, 1.0, 0.0), top=fur_d, bot=cream)
    tube(b, [(0.0, 0.490, 0.210), (0.0, 0.545, 0.320),
             (0.0, 0.528, 0.420)],
         [(0.125, 0.135), (0.158, 0.168), (0.135, 0.145)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=cream, cap0=True, cap1=True)
    # 奶油色吻部（短一截、略上抬，别成鸟喙）+ 深鼻头
    # 吻管灰上奶油下：侧面读成狼嘴，不是贴了块白色方块
    tube(b, [(0.0, 0.512, 0.392), (0.0, 0.502, 0.492)],
         [(0.080, 0.090), (0.052, 0.058)], fur, seg=6,
         ref=(0.0, 1.0, 0.0), top=fur_d, bot=cream, cap1=True,
         cap1_col=sh(cream, 0.98))
    disc_z(b, 0.0, 0.502, 0.488, 0.504, 0.022, 0.026, C_NOSE, seg=6)
    # 尖耳（从颅顶长出）+ 更亮的奶油内耳：只有外侧深灰时，正面看耳朵是两块黑片
    for s in (-1.0, 1.0):
        tube(b, [(s * 0.055, 0.650, 0.290), (s * 0.072, 0.740, 0.275),
                 (s * 0.082, 0.800, 0.258)],
             [(0.032, 0.058), (0.026, 0.045), (0.006, 0.007)],
             fur_d, seg=4, ref=(0.0, 0.0, 1.0), cap1=True)
        tube(b, [(s * 0.058, 0.666, 0.316), (s * 0.072, 0.738, 0.298)],
             [(0.010, 0.034), (0.006, 0.020)], cream, seg=4,
             ref=(0.0, 0.0, 1.0), cap1=True)
    # 奶油胸（围兜）已在躯干前盖 cap1_col 处理
    # 眼贴 + 腮红（更朝前，正面也能看见两只眼）
    for s in (-1.0, 1.0):
        eye_patch(b, s, 0.120, 0.578, 0.424, 0.50, 1.0, 0.041)
        b.plate(s * 0.135, 0.512, 0.438, 0.044, 0.023,
                (s * 0.45, 0.0, 1.0), C_BLUSH)
    # 大尾：基部粗、中段最粗、末端奶油色
    tube(b, [(0.0, 0.400, -0.300), (0.0, 0.462, -0.415),
             (0.0, 0.500, -0.522), (0.0, 0.462, -0.598)],
         [(0.060, 0.056), (0.086, 0.080), (0.070, 0.066), (0.030, 0.028)],
         fur_d, seg=6, ref=(1.0, 0.0, 0.0), cap1=True,
         cap1_col=sh(cream, 1.06))
    shade_animal(b, 0.081, leg_top=0.28)
    scale_b(b, 1.34)
    return b


# ══════════════════════════════════════════════════════════════════
# 骨架：轴心全部用建模坐标（x 右 / y 上 / z 前）
#   head = 关节（旋转中心）；腿/臂的方块都向关节另一侧插 5~6 cm，藏在父件内部
# ══════════════════════════════════════════════════════════════════
BONES = {
    "human": [
        ("root", (0, 0.0, 0), (0, 0.18, 0), None),
        ("hips", (0, 0.450, 0), (0, 0.610, 0), "root"),
        ("spine", (0, 0.505, 0), (0, 1.000, 0), "hips"),
        ("head", (0, 1.000, 0), (0, 1.570, 0), "spine"),
        ("arm_L", (0.215, 0.965, 0), (0.215, 0.600, 0), "spine"),
        ("arm_R", (-0.215, 0.965, 0), (-0.215, 0.600, 0), "spine"),
        ("leg_L", (0.093, 0.505, 0), (0.093, 0.0, 0), "hips"),
        ("leg_R", (-0.093, 0.505, 0), (-0.093, 0.0, 0), "hips"),
        ("cape", (0, 0.955, -0.168), (0, 0.540, -0.190), "spine"),
    ],
}

# 行走：三姿势循环（接触 A / 过渡 B / 反向接触 -A），关键帧 1·5·9·13，
#       第 13 帧 = 第 1 帧 → 12 帧无缝循环（24 fps 下 0.5 s 一步）。
WALK = {
    "human": [{"leg_L": 26, "leg_R": -26, "arm_L": -20, "arm_R": 20,
               "spine": 3, "head": -2, "cape": 4},
              {"leg_L": 0, "leg_R": 0, "arm_L": 0, "arm_R": 0,
               "spine": 2, "head": -1, "cape": 2},
              {"leg_L": -26, "leg_R": 26, "arm_L": 20, "arm_R": -20,
               "spine": 3, "head": -2, "cape": 4}],
}

# 站立微姿态（不是 T-pose，用来验"静止不露缝"）
STAND = {"spine": 1, "head": -1}

# 待机：4 姿势循环（呼吸），关键帧 1·13·25·37·49（48 帧 = 2 s）。
IDLE = {
    "human": [{"spine": 1.0, "head": -1.0, "arm_L": 1.5, "arm_R": -1.5,
               "cape": 1.0},
              {"spine": 2.4, "head": 0.6, "arm_L": 3.0, "arm_R": -3.0,
               "cape": 2.0},
              {"spine": 1.0, "head": -1.0, "arm_L": 1.5, "arm_R": -1.5,
               "cape": 1.0},
              {"spine": 0.2, "head": -2.4, "arm_L": 0.4, "arm_R": -0.4,
               "cape": 0.4}],
}
IDLE_FRAMES = (1, 13, 25, 37, 49)

# 奔跑：4 姿势循环，关键帧 1·3·5·7·9 = 8 帧 0.33 s 一个步幅；
#       脚底逐帧压回地面（root 竖直补偿）。
RUN = {
    "human": [{"leg_L": 38, "leg_R": -38, "arm_L": -32, "arm_R": 32,
               "spine": 8, "head": -5, "cape": 8},
              {"leg_L": 6, "leg_R": -6, "arm_L": -2, "arm_R": 2,
               "spine": 6, "head": -2, "cape": 5},
              {"leg_L": -38, "leg_R": 38, "arm_L": 32, "arm_R": -32,
               "spine": 8, "head": -5, "cape": 8},
              {"leg_L": -6, "leg_R": 6, "arm_L": 2, "arm_R": -2,
               "spine": 6, "head": -2, "cape": 5}],
}
RUN_FRAMES = (1, 3, 5, 7, 9)


def M(x, y, z):
    return (x, -z, y)


def build_armature(name, sp, dressed):
    data = bpy.data.armatures.new(name)
    arm = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(arm)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    for bn, h, t, par in BONES[sp]:
        if bn == "cape" and not dressed:
            continue
        eb = data.edit_bones.new(bn)
        eb.head = Vector(M(*h))
        eb.tail = Vector(M(*t))
        eb.roll = 0.0
        if par:
            eb.parent = data.edit_bones[par]
            eb.use_connect = False
    bpy.ops.object.mode_set(mode="OBJECT")
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
    return arm


def bind(ob, arm, groups):
    for bn, idx in groups.items():
        if bn in arm.pose.bones:
            vg = ob.vertex_groups.new(name=bn)
            vg.add(list(idx), 1.0, "REPLACE")
    ob.parent = arm
    mod = ob.modifiers.new("Armature", "ARMATURE")
    mod.object = arm
    mod.use_vertex_groups = True
    mod.use_bone_envelopes = False


def leg_groups(groups):
    return [g for g in groups if g.startswith("leg_")]


def foot_info(ob, groups):
    """当前帧每只脚的最低点（Blender z，地面 = 0）。"""
    dg = bpy.context.evaluated_depsgraph_get()
    me = ob.evaluated_get(dg).to_mesh()
    per = {}
    for g in leg_groups(groups):
        per[g] = min((ob.matrix_world @ me.vertices[i].co).z for i in groups[g])
    ob.evaluated_get(dg).to_mesh_clear()
    return per


def root_up_scale(arm, ob, groups):
    """root 骨局部 Y 每 1 m 对应世界 z 多少米（轴心换算实测，不靠猜）。"""
    root = arm.pose.bones["root"]
    root.location = (0.0, 0.0, 0.0)
    bpy.context.view_layer.update()
    z0 = min(foot_info(ob, groups).values())
    root.location = (0.0, 0.1, 0.0)
    bpy.context.view_layer.update()
    z1 = min(foot_info(ob, groups).values())
    root.location = (0.0, 0.0, 0.0)
    bpy.context.view_layer.update()
    return (z1 - z0) / 0.1


def build_action(arm, ob, groups, name, poses, frames, ground=False):
    """poses = 关键姿势；frames = 关键帧号（末帧 = 首帧，无缝循环）。
    ground=True：逐帧竖直压 root，让最低脚底正好落在 z=0（不穿地、不浮空）。"""
    sc = bpy.context.scene
    sc.frame_start, sc.frame_end = frames[0], frames[-1]
    sc.render.fps = 24
    if arm.animation_data:
        arm.animation_data.action = None       # 让 keyframe_insert 新建一条独立 action
    k_up = root_up_scale(arm, ob, groups) if ground else 0.0
    for f, ang in zip(frames, list(poses) + [poses[0]]):
        reset_pose(arm)
        set_pose(arm, ang)
        for pb in arm.pose.bones:
            pb.keyframe_insert("rotation_quaternion", frame=f)
    act = arm.animation_data.action
    act.name = name
    act.use_fake_user = True
    try:
        act.use_frame_range = True
        act.frame_start, act.frame_end = frames[0], frames[-1]
    except Exception:
        pass
    if ground:
        root = arm.pose.bones["root"]
        for f in range(frames[0], frames[-1] + 1):
            sc.frame_set(f)
            root.location = (0.0, 0.0, 0.0)
            bpy.context.view_layer.update()
            mz = min(foot_info(ob, groups).values())
            root.location = (0.0, -mz / k_up if abs(k_up) > 1e-6 else -mz, 0.0)
            root.keyframe_insert("location", frame=f)
    return act


def report_feet(ob, groups, name, frames):
    """逐帧量脚底：负数 = 扎进地面，正数 = 浮空。"""
    sc = bpy.context.scene
    pen, flt, swing = 0.0, 0.0, 0.0
    print("[foot] %-22s 逐帧脚底（mm，负=穿地 正=离地）" % name)
    for f in range(frames[0], frames[-1] + 1):
        sc.frame_set(f)
        bpy.context.view_layer.update()
        per = foot_info(ob, groups)
        lo = min(per.values())
        hi = max(per.values())
        pen = min(pen, lo)
        flt = max(flt, lo)
        swing = max(swing, hi)
        print("   f%-2d  " % f + "  ".join("%s %+6.1f" % (g.replace("leg_", ""), v * 1000)
                                           for g, v in sorted(per.items()))
              + "   | 最低 %+6.1f  摆动脚 %+6.1f" % (lo * 1000, hi * 1000))
    print("[foot] %-22s 汇总：最深穿地 %.1f mm；最低脚最大离地 %.1f mm；"
          "摆动脚最高 %.1f mm" % (name, -pen * 1000, flt * 1000, swing * 1000))
    return -pen * 1000, flt * 1000


def reset_pose(arm):
    for pb in arm.pose.bones:
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.location = (0.0, 0.0, 0.0)


def set_pose(arm, ang, bob=0.0):
    """ang = {骨名: 绕世界 X 轴角度}；正角 = 向后摆。"""
    for bn, deg in ang.items():
        pb = arm.pose.bones.get(bn)
        if pb is None:
            continue
        m = pb.bone.matrix_local.to_3x3()
        axis = (m.inverted() @ Vector((1.0, 0.0, 0.0))).normalized()
        pb.rotation_quaternion = Quaternion(axis, math.radians(deg))
    if bob and "root" in arm.pose.bones:
        arm.pose.bones["root"].location = (0.0, bob, 0.0)


# ══════════════════════════════════════════════════════════════════
# 场景 / 渲染（与 build_char_block.py 同口径：1600×1000，82.5 px/m）
# ══════════════════════════════════════════════════════════════════
C_GROUND = Q.hexc("#7C9155")
C_GRASS = Q.hexc("#6C8A47")
C_GRASS_L = Q.hexc("#87A05C")
C_ROCK = Q.hexc("#8C8880")
C_ROCK_D = Q.hexc("#6F6B64")
C_BARK = Q.hexc("#6B5A45")
C_LEAF = Q.hexc("#5C7A44")
C_LEAF_L = Q.hexc("#6F8C50")


def _sect(hx, hz, ch):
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
            dx, dz = rng.uniform(-0.12, 0.12), rng.uniform(-0.10, 0.10)
            cube(b, x + dx - 0.018, 0.0, z + dz - 0.03,
                 x + dx + 0.018, hh, z + dz + 0.03,
                 C_GRASS if i % 2 else C_GRASS_L)
    out.append(Q.build("prp_grass", b))
    b = Q.QB()
    rng = random.Random(11)
    # 原来在 (2.1, .30, -.20)：侧视相机 (x=2.6, z=0) 正好埋在石头里，
    # 矮兽（肉食 h=0.94 → 机位 0.56 m）整张图被石头挡住。挪到侧轴之外。
    b.lump((2.35, 0.30, -1.85), 0.58, rng, res=2, squash=0.72, amp=0.30,
           col_top=C_ROCK, col_bot=C_ROCK_D)
    out.append(Q.build("prp_rock", b))
    b = Q.QB()
    tx, tz = -2.9, -0.9
    prism(b, [(0.0, tx, tz, 0.11, 0.11), (1.95, tx, tz, 0.075, 0.075)],
          C_BARK, 0.02, top=sh(C_BARK, 1.06))
    rng = random.Random(21)
    b.lump((tx - 0.05, 2.45, tz + 0.02), 0.95, rng, res=2, squash=0.72, amp=0.26,
           col_top=C_LEAF_L, col_bot=C_LEAF)
    out.append(Q.build("prp_tree", b))
    return out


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
    cam = bpy.data.objects.new("RigCam", bpy.data.cameras.new("RigCam"))
    sc.collection.objects.link(cam)
    cam.data.sensor_fit = "VERTICAL"
    cam.data.sensor_height = 24.0
    sc.camera = cam
    return cam


def shot(cam, path, pos, tgt, lens):
    cam.location = Vector(M(*pos))
    cam.data.lens = lens
    cam.rotation_euler = (Vector(M(*tgt)) - cam.location).to_track_quat(
        "-Z", "Y").to_euler()
    sc = bpy.context.scene
    sc.camera = cam
    sc.render.resolution_x, sc.render.resolution_y = 1600, 1000
    sc.render.film_transparent = False
    sc.render.image_settings.color_mode = "RGB"
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


def shot_mask(path, keep):
    sc = bpy.context.scene
    hidden = []
    for o in bpy.data.objects:
        if o.type == "MESH" and o not in keep and not o.hide_render:
            o.hide_render = True
            hidden.append(o)
    sc.render.film_transparent = True
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    sc.render.film_transparent = False
    sc.render.image_settings.color_mode = "RGB"
    for o in hidden:
        o.hide_render = False


VIEWS = {  # (相机位置, 目标, 焦距)
    # 1600×1000 / 26 mm 在 2.6 m 处画面高只有 2.25 m，坐骑 1.96 m + 人 1.86 m
    # 在 3/4 机位（2.37 m）会顶到画框（实测 y.min=0）。统一退到 3.1~3.3 m。
    "34": lambda h: ((1.32, h * 0.62, 2.52), (0.0, h * 0.47, 0.0), 26.0),
    "front": lambda h: ((0.0, h * 0.62, 3.10), (0.0, h * 0.47, 0.0), 26.0),
    "side": lambda h: ((3.10, h * 0.60, 0.0), (0.0, h * 0.45, 0.0), 26.0),
}

# 动物只有 0.9~1.2 m 高，用同一套 3.1 m 机位会缩成一个小点：单独给近机位。
ANIMAL_VIEWS = {
    "34": ((1.55, 0.95, 2.55), (0.0, 0.55, 0.0), 35.0),
    "front": ((0.0, 0.88, 3.20), (0.0, 0.55, 0.0), 35.0),
    "side": ((3.30, 0.88, 0.0), (0.0, 0.52, 0.0), 35.0),
}


def render_static(cam, name, keep):
    """静态模型预览：只留地面 + 本体，草/石/树会挡住 1 m 高动物的近景。"""
    hidden = []
    for o in bpy.data.objects:
        if o.type == "MESH" and o not in keep and o.name != "prp_ground":
            o.hide_render = True
            hidden.append(o)
    for view, (pos, tgt, lens) in ANIMAL_VIEWS.items():
        shot(cam, os.path.join(RAW, "%s_%s.png" % (name, view)), pos, tgt, lens)
    for o in hidden:
        o.hide_render = False


def measure_joints(ob, b, sp, label):
    """最大摆角那一帧下量硬绑余量，负数 = 已经戳出父件。
      · 人：臂顶比躯干顶高多少 / 腿顶背角比内裤背板越出多少
      · 兽：腿顶最高点距兽身底面还有多少（>0 表示腿始终插在兽身里）
    """
    dg = bpy.context.evaluated_depsgraph_get()
    # 先把 root 的落地补偿清零：肩/髋余量是姿势本身的几何量，不能被整体上下平移
    # 带偏（否则 z>0.66 的筛选会漏掉腿顶顶点）。
    root = ob.parent.pose.bones.get("root") if ob.parent else None
    saved = root.location.copy() if root else None
    if root:
        root.location = (0.0, 0.0, 0.0)
        bpy.context.view_layer.update()
        dg = bpy.context.evaluated_depsgraph_get()
    me = ob.evaluated_get(dg).to_mesh()

    def P(i):
        return ob.matrix_world @ me.vertices[i].co

    if sp == "human":
        body = b.g["hips"]
        torso_top = max(P(i).z for i in b.g["spine"])
        arm_top = max(P(i).z for i in b.g["arm_L"] + b.g["arm_R"])
        hip_back = max(P(i).y for i in body)
        # 用静止网格的顶点高度挑「腿顶」：姿态后 z 会随摆角上下跑，
        # 用姿态高度筛会在 38° 时把真正越出的那个角漏掉。
        top_z = HUMAN_P["hip"] + 0.01
        leg_top = [i for i in b.g["leg_L"] + b.g["leg_R"]
                   if ob.data.vertices[i].co.z > top_z]
        leg_back = max(P(i).y for i in leg_top)
        ob.evaluated_get(dg).to_mesh_clear()
        out = ((arm_top - torso_top) * 1000, (leg_back - hip_back) * 1000)
        if root:
            root.location = saved
            bpy.context.view_layer.update()
        print("[joint] %-8s %-5s：臂顶高出躯干顶 %+d mm；"
              "腿顶背角越出内裤背板 %+d mm" % (label, sp, round(out[0]), round(out[1])))
        return out
    body_bot = min(P(i).z for i in b.g["body"])
    legs = [g for g in b.g if g.startswith("leg_")]
    ins = min(max(P(i).z for i in b.g[g]) for g in legs) - body_bot
    ob.evaluated_get(dg).to_mesh_clear()
    if root:
        root.location = saved
        bpy.context.view_layer.update()
    print("[joint] %-8s %-5s：腿顶仍插入兽身 %+d mm（>0 = 不脱开）"
          % (label, sp, round(ins * 1000)))
    return (ins * 1000,)


def measure_gap(ob, groups, ga, gb):
    """姿态后两组的 x 向最小间距（>0 即证明两件在 x 上完全分离，任何摆角都不相交）。"""
    dg = bpy.context.evaluated_depsgraph_get()
    me = ob.evaluated_get(dg).to_mesh()
    a = [ob.matrix_world @ me.vertices[i].co for i in groups[ga]]
    bb = [ob.matrix_world @ me.vertices[i].co for i in groups[gb]]
    out = min(v.x for v in bb) - max(v.x for v in a)
    ob.evaluated_get(dg).to_mesh_clear()
    return out


# ══════════════════════════════════════════════════════════════════
def main():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    props = build_props()
    cam = color_setup()
    report = []

    # ── 静态动物：creature.gd 自己按连通性拆 4 条腿，所以这里只导出静态网格。
    #    鹿/野猪/狼 各自连通、各自配色，剪影与色相都能区分。
    for sp, fn in (("deer", geo_deer), ("boar", geo_boar), ("wolf", geo_wolf)):
        if ONLY and sp not in ONLY:
            continue
        name = "qt_cute_v5_" + sp
        b = fn()
        ob = Q.build(name, b)
        ob.data.validate(verbose=False, clean_customdata=False)
        mn = min(v.co.z for v in ob.data.vertices)
        mx = max(v.co.z for v in ob.data.vertices)
        h = mx - mn
        print("[v5] %-22s tris=%3d h=%.3f y0=%.4f"
              % (name, len(ob.data.polygons) * 2, h, mn))
        if not NO_RENDER:
            render_static(cam, name, [ob])
        ok = Q.export_glb(os.path.join(RIG_DIR, name + ".glb"), [ob])
        report.append((name, len(ob.data.polygons) * 2, 0, ["static"], ok))
        bpy.data.objects.remove(ob, do_unlink=True)

    for sp, dressed in (("human", False), ("human", True)):
        if ONLY and sp not in ONLY:
            continue
        name = "qt_cute_v5_%s%s" % (sp, "_dressed" if dressed else "")
        b, cape_b = geo_human(dressed)
        ob = Q.build(name, b)
        ob.data.validate(verbose=False, clean_customdata=False)
        arm = build_armature("rig_v5_" + sp + ("_dressed" if dressed else ""), sp, dressed)
        bind(ob, arm, b.g)
        cape = None
        if cape_b is not None:
            cape = Q.build(name + "_cape", cape_b)
            bind(cape, arm, cape_b.g)
        mn = min((ob.matrix_world @ v.co).z for v in ob.data.vertices)
        mx = max((ob.matrix_world @ v.co).z for v in ob.data.vertices)
        h = mx - mn
        print("[rig] %-24s tris=%3d bones=%2d h=%.3f y0=%.4f"
              % (name, len(ob.data.polygons) * 2, len(arm.pose.bones), h, mn))

        keep = [ob] + ([cape] if cape else [])

        def render_state(tag, frames_to_shot):
            for i, f in enumerate(frames_to_shot):
                bpy.context.scene.frame_set(f)
                bpy.context.view_layer.update()
                for view in ("34", "side"):
                    pos, tgt, lens = VIEWS[view](h)
                    base_p = "%s_%s%d_%s" % (name, tag, i + 1, view)
                    shot(cam, os.path.join(RAW, base_p + ".png"), pos, tgt, lens)
                    shot_mask(os.path.join(RAW, "_m_" + base_p + ".png"), keep)
                    if cape:
                        shot_mask(os.path.join(RAW, "_c_" + base_p + ".png"), [cape])
                        shot_mask(os.path.join(RAW, "_b_" + base_p + ".png"), [ob])

        def with_cape(poses, angs):
            """披风独立骨：随身动作给一点后摆，x 向与臂始终分离。"""
            if cape is None:
                return poses
            return [dict(p, cape=a) for p, a in zip(poses, angs)]

        # ── Idle（待机呼吸，脚不动）
        build_action(arm, ob, b.g, "Idle",
                     with_cape(IDLE[sp], (0, 2, 0, -2)), IDLE_FRAMES)
        if not NO_RENDER:
            render_state("idle", (1, 13, 25))

        # ── Walk（脚底逐帧压回地面）
        build_action(arm, ob, b.g, "Walk",
                     with_cape(WALK[sp], (3, 1.5, 3)), (1, 5, 9, 13), ground=True)
        bpy.context.scene.frame_set(1)
        bpy.context.view_layer.update()
        wj = measure_joints(ob, b, sp, "walk")
        report_feet(ob, b.g, name + " walk", (1, 5, 9, 13))
        if not NO_RENDER:
            render_state("walk", (1, 5, 9))

        # ── Run（幅度 1.45~1.7 倍，脚底逐帧压回地面）
        build_action(arm, ob, b.g, "Run",
                     with_cape(RUN[sp], (10, 6, 10, 6)), RUN_FRAMES, ground=True)
        bpy.context.scene.frame_set(1)
        bpy.context.view_layer.update()
        rj = measure_joints(ob, b, sp, "run")
        report_feet(ob, b.g, name + " run", RUN_FRAMES)
        if sp == "human":
            print("[joint] %-20s 幅度加大后增量：臂顶 %+d mm（walk %+d → run %+d）；"
                  "腿顶背角 %+d mm（walk %+d → run %+d）"
                  % (name, round(rj[0] - wj[0]), round(wj[0]), round(rj[0]),
                     round(rj[1] - wj[1]), round(wj[1]), round(rj[1])))
        else:
            print("[joint] %-20s 幅度加大后：腿顶插入 %+d mm（walk %+d → run %+d，变化 %+d）"
                  % (name, round(rj[0]), round(wj[0]), round(rj[0]), round(rj[0] - wj[0])))
        if not NO_RENDER:
            render_state("run", (1, 3, 5))

        # ── 披风穿插实测：把臂摆到 30°，量 x 向间距
        if cape is not None:
            reset_pose(arm)
            set_pose(arm, {"arm_L": -30, "arm_R": 30, "cape": -12})
            bpy.context.view_layer.update()
            dg = bpy.context.evaluated_depsgraph_get()
            me = ob.evaluated_get(dg).to_mesh()
            arm_min_x = min((ob.matrix_world @ me.vertices[i].co).x
                            for i in b.g["arm_L"])
            ob.evaluated_get(dg).to_mesh_clear()
            dg2 = bpy.context.evaluated_depsgraph_get()
            me2 = cape.evaluated_get(dg2).to_mesh()
            cape_max_x = max((cape.matrix_world @ me2.vertices[i].co).x
                             for i in cape_b.g["cape"])
            cape.evaluated_get(dg2).to_mesh_clear()
            print("[rig] 披风实测 摆臂 30°：臂内表面 x=%.4f，披风外缘 x=%.4f，"
                  "间距 %.4f m" % (arm_min_x, cape_max_x, arm_min_x - cape_max_x))
            reset_pose(arm)
            set_pose(arm, STAND)

        bpy.context.scene.frame_set(1)
        # 三条动作（Idle / Walk / Run）都留在 blend 里一起导出；其它物种的在
        # 上一轮已删干净，所以 GLB 里正好三条。
        ok = export_skinned(os.path.join(RIG_DIR, name + "_anim.glb"), keep, arm)
        acts = [a.name for a in bpy.data.actions]
        report.append((name + "_anim", len(ob.data.polygons) * 2,
                       len(arm.pose.bones), acts, ok))
        for a in list(bpy.data.actions):
            bpy.data.actions.remove(a)
        bpy.data.objects.remove(ob, do_unlink=True)
        if cape:
            bpy.data.objects.remove(cape, do_unlink=True)
        bpy.data.objects.remove(arm, do_unlink=True)

    print("[rig] export ok: %s" % report)


def export_skinned(path, objs, arm):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs + [arm]:
        o.select_set(True)
    bpy.context.view_layer.objects.active = arm
    base = dict(filepath=path, export_format="GLB", use_selection=True,
                export_apply=False, export_yup=True, export_skins=True,
                export_animations=True, export_animation_mode="ACTIONS",
                export_rest_position_armature=True)
    for extra in ({"export_vertex_color": "MATERIAL", "export_all_vertex_colors": True},
                  {"export_vertex_color": "ACTIVE"},
                  {"export_colors": True},
                  {}):
        try:
            bpy.ops.export_scene.gltf(**base, **extra)
            return True
        except TypeError as exc:
            print("[rig] export retry:", exc)
        except Exception as exc:                      # noqa: BLE001
            print("[rig] export FAIL:", exc)
            return False
    return False


main()
