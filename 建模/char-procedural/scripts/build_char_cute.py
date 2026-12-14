# -*- coding: utf-8 -*-
"""build_char_cute.py — 可爱风角色概念生成器（人类基础体 + 动物）

与 quad-procedural 的关系：
  * 只 import quad_lib（纯四边 QB / 逐面顶点色 / GLB 导出），不 import build_quad_set
    （那个文件在被 import 时会跑整库构建）；
  * 输出独立目录 assets/char_cute，概念阶段不写 assets/quad，避免污染
    spec_audit 的 54 件基线；
  * 材质与描边沿用管线：单材质 QuadVCOL（顶点色直连），世界侧靠
    scripts/outline_pass.gd + OutlinePreset.world_preset() 的全屏深度软描边，
    不需要反壳描边几何。

坐标：v(x, y=离地高度, z=进深)，+Z 为正面；脚底严格 y=0。
朝向：与全库一致，Godot 中 +Z 为正面。

用法：
  blender --background --factory-startup --python-exit-code 1 \
    --python build_char_cute.py -- --export "D:\\游戏\\建模\\godot\\assets\\char_cute" \
    --shots "D:\\游戏\\_shots\\char_cute"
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


EXPORT_DIR = arg("--export", r"D:\游戏\建模\godot\assets\char_cute")
SHOT_DIR = arg("--shots", r"D:\游戏\_shots\char_cute")
ONLY = [s.strip() for s in arg("--only", "").split(",") if s.strip()]
NO_RENDER = "--no-render" in ARGS
# 块面化 A/B：只写子目录，正式 8 件不动
BLOCKY = "--blocky" in ARGS
AB_DIR = arg("--ab-export", os.path.join(EXPORT_DIR, "ab"))
os.makedirs(EXPORT_DIR, exist_ok=True)
os.makedirs(SHOT_DIR, exist_ok=True)

# ══════════════════════════════════════════════════════════════════
# 色板（沿用全库低饱和暖土纪律；皮肤/布各一组，眼睛归入发色暗档）
# ══════════════════════════════════════════════════════════════════
C_SKIN = Q.hexc("#C08A63")      # 皮肤主色（暖土，比 C_CLOTH 亮一档）
C_SKIN_D = Q.hexc("#96684A")    # 背光/内侧
C_CLOTH = Q.hexc("#A8503F")     # 内裤主色（砖红，低饱和）
C_CLOTH_D = Q.hexc("#78382C")   # 腰带 / 裤口
C_HAIR = Q.hexc("#4A3728")      # 头发主色
C_HAIR_L = Q.hexc("#6B523C")    # 发梢受光
C_EYE = Q.hexc("#2A211A")       # 眼睛（归入发色暗档，不新增色系）
C_FUR_D = Q.hexc("#56514A")
C_FUR = Q.hexc("#78746E")
C_FUR_L = Q.hexc("#7F7B77")
C_SOIL = Q.hexc("#6A5138")
C_ROOF_D = Q.hexc("#4F4536")


def sh(c, k):
    return tuple(min(1.0, x * k) for x in c)


# ══════════════════════════════════════════════════════════════════
# 纯 quad 扫掠工具（与 build_quad_set 的 _char_tube 同一套基向量约定）
# ══════════════════════════════════════════════════════════════════
_CH_LIGHT = (-0.72, 0.22, -0.66)


def _dir(p):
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
        tan.append(_dir(d))
    out = []
    for t in tan:
        dot = t[0] * ref[0] + t[1] * ref[1] + t[2] * ref[2]
        u = [ref[k] - t[k] * dot for k in range(3)]
        if u[0] * u[0] + u[1] * u[1] + u[2] * u[2] < 1e-8:
            alt = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
            dot = t[0] * alt[0] + t[1] * alt[1] + t[2] * alt[2]
            u = [alt[k] - t[k] * dot for k in range(3)]
        u = _dir(u)
        v = (t[1] * u[2] - t[2] * u[1], t[2] * u[0] - t[0] * u[2],
             t[0] * u[1] - t[1] * u[0])
        out.append((u, v))
    return out


def _cap(b, row, col, seg, flip=False, k=0.94):
    """用 seg/2-1 个 quad 封平面盖，不产生三角。"""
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
    """沿折线扫 N 棱变径管（纯 quad）。

    radii[i] = (r_u, r_v) 或标量；u 由 ref 投影得到，v = t × u。
    竖直肢体用 ref=(0,0,1)：u=进深、v=左右；
    沿 +Z 的身体用 ref=(0,1,0)：u=高度、v=左右。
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
            cc = c
            if top is not None and n[1] > 0.52:
                cc = top
            elif bot is not None and n[1] < -0.52:
                cc = bot
            d = n[0] * _CH_LIGHT[0] + n[1] * _CH_LIGHT[1] + n[2] * _CH_LIGHT[2]
            b.quad(lo[k], lo[j], hi[j], hi[k], sh(cc, 0.94 + 0.32 * d))
    if cap0:
        _cap(b, rows[0], cap0_col or col, seg, True, cap_k)
    if cap1:
        _cap(b, rows[-1], cap1_col or col, seg, False, cap_k)


def disc_z(b, x, y, z0, z1, rh, rw, col, seg=8, k=0.96):
    """朝 +Z 的扁圆片（眼睛、嘴、鼻、腮红）：从 z0 伸到 z1，末端封盖。"""
    tube(b, [(x, y, z0), (x, y, z1)], [(rh, rw), (rh * 0.90, rw * 0.90)],
         col, seg=seg, ref=(0.0, 1.0, 0.0), rot=0.0, cap1=True, cap_k=k)


def eye_pair(b, s, x, y, z, dx, dz, rh, rw, hl_col, ln=0.12, hl=0.026):
    """一对朝「前外上」的眼球 + 高光，s=±1 表示左右侧。

    兽头是沿 +Z 的桶，纯侧向（disc_x）的眼球从正面只剩一条竖边，脸是空的；
    改成本朝 +Z、向外偏 dx 的角度，正面和 3/4 都能读成眼睛，侧面也不塌。
    (x,y,z) 是眼球根部（埋在头内的点），朝外走 ln 米到球面外。
    """
    L = math.sqrt(dx * dx + dz * dz) or 1e-9
    ux, uz = s * dx / L, dz / L
    tube(b, [(s * x, y, z), (s * x + ux * ln, y, z + uz * ln)],
         [(rh, rw), (rh * 0.90, rw * 0.90)], C_EYE, seg=8,
         ref=(0.0, 1.0, 0.0), cap1=True)
    b.plate(s * x + ux * (ln + 0.004), y + hl * 0.5, z + uz * (ln + 0.004),
            hl, hl, (ux, 0.10, uz), hl_col)


def boxy(b, pts, halfs, col, seg=4, ref=(0.0, 1.0, 0.0), cap0=True, cap1=True):
    """方截面扫掠（鞋/蹄）：4 棱 + 45° 旋转 = 轴对齐矩形截面。"""
    radii = [(hh * 1.41421356, hw * 1.41421356) for (hh, hw) in halfs]
    tube(b, pts, radii, col, seg=seg, ref=ref, rot=math.pi * 0.25,
         cap0=cap0, cap1=cap1)


# ══════════════════════════════════════════════════════════════════
# 人类基础体
# ══════════════════════════════════════════════════════════════════
# 头部纵剖面：下巴窄 → 颧部最宽 → 颅顶按球面收圆。
# 末项必须接近 0，否则头顶成平口，发壳会读成「扣了个桶」。
HEAD_PROFILE = [
    (0.00, 0.42, 0.46),
    (0.12, 0.76, 0.79),
    (0.30, 0.95, 0.97),
    (0.55, 1.00, 1.00),
    (0.80, 0.83, 0.85),
    (0.92, 0.58, 0.60),
    (1.00, 0.16, 0.17),
]

# H=总高；head_h=头高（下巴到头顶）；head_w/head_d=头半宽/半深
HUMAN_VARIANTS = {
    # A 团子：2.4 头身，最高可爱度，四肢最短
    "a": dict(H=1.45, head_h=0.600, head_w=0.278, head_d=0.232,
              hip=0.460, shoulder=0.820,
              tw=(0.165, 0.190, 0.198, 0.185), td=(0.142, 0.168, 0.160, 0.144),
              leg_x=0.095, foot_x=0.118, leg_r=(0.088, 0.072, 0.058),
              arm_x=0.225, arm_r=(0.060, 0.052), hand_y=0.515,
              detail=2, hair="bob"),
    # B 标准：2.85 头身，推荐档
    "b": dict(H=1.58, head_h=0.555, head_w=0.258, head_d=0.214,
              hip=0.505, shoulder=0.985,
              tw=(0.160, 0.185, 0.192, 0.180), td=(0.138, 0.164, 0.156, 0.140),
              leg_x=0.093, foot_x=0.117, leg_r=(0.082, 0.068, 0.055),
              arm_x=0.215, arm_r=(0.056, 0.049), hand_y=0.560,
              detail=2, hair="bob"),
    # C 少年：3.3 头身，最接近现有 qt_hero 的比例
    "c": dict(H=1.70, head_h=0.515, head_w=0.238, head_d=0.196,
              hip=0.565, shoulder=1.145,
              tw=(0.155, 0.180, 0.188, 0.176), td=(0.136, 0.160, 0.152, 0.136),
              leg_x=0.096, foot_x=0.120, leg_r=(0.078, 0.064, 0.052),
              arm_x=0.210, arm_r=(0.053, 0.046), hand_y=0.620,
              detail=2, hair="short"),
}


def _head_radius(P, t):
    """按 HEAD_PROFILE 线性插值：返回 (半深, 半宽)。"""
    for i in range(len(HEAD_PROFILE) - 1):
        t0, d0, w0 = HEAD_PROFILE[i]
        t1, d1, w1 = HEAD_PROFILE[i + 1]
        if t0 <= t <= t1:
            k = (t - t0) / (t1 - t0) if t1 > t0 else 0.0
            return (P["head_d"] * (d0 + (d1 - d0) * k),
                    P["head_w"] * (w0 + (w1 - w0) * k))
    return (P["head_d"] * 0.16, P["head_w"] * 0.17)


# 发际线（相对头高的 t）：k=0 正前 → 3 正后。
# 前三列高度接近，正面看是「平刘海」；从耳后往后颈下降。
_HAIR_T0 = (0.56, 0.53, 0.44, 0.28, 0.44, 0.53)
# 短发型：后颈也抬高，整颗发壳像「贴头短发」
_HAIR_SHORT = (0.55, 0.52, 0.47, 0.37, 0.47, 0.52)


def hair_shell(b, P, chin, hh, col, layers=5, t0=None):
    """颅顶发壳：一圈高度随角度变化的下缘 + 向上收成穹顶 + 下缘厚度环。

    不用悬空刘海——刘海是几根细管，正交小图里读成「挂在额头的须」；
    改成让发壳自身前缘下探，发际线就是一条连续的弧。
    """
    seg = 6
    hem = t0 or _HAIR_T0
    rows = []
    for i in range(layers):
        f = i / float(layers - 1)
        row = []
        for k in range(seg):
            t = hem[k] + (1.025 - hem[k]) * (f ** 0.85)
            rd, rw = _head_radius(P, min(t, 0.995))
            # 下缘几乎贴头皮（不留可见缝），向上只鼓起一点点——厚了就成了「帽檐」
            pad = 0.008 + 0.010 * (f ** 0.6)
            a = math.tau * k / seg
            row.append(b.v(math.sin(a) * (rw + pad),
                           chin + t * hh,
                           math.cos(a) * (rd + pad) + 0.006))
        rows.append(row)
    for i in range(layers - 1):
        f = i / float(layers - 2)
        c = sh(col, 0.96 + 0.18 * f)
        for k in range(seg):
            j = (k + 1) % seg
            b.quad(rows[i][k], rows[i][j], rows[i + 1][j], rows[i + 1][k], c)
    _cap(b, rows[-1], sh(col, 0.98), seg, False, 1.0)


def build_human(key):
    P = HUMAN_VARIANTS[key]
    detail = P["detail"]
    H = P["H"]
    chin = H - P["head_h"]
    hh = P["head_h"]
    hd, hw = P["head_d"], P["head_w"]
    hip, sh_y = P["hip"], P["shoulder"]
    skin, skin_d = C_SKIN, C_SKIN_D
    hair = C_HAIR
    cloth, cloth_d = C_CLOTH, C_CLOTH_D
    b = Q.QB()

    # ---- 躯干：胯 → 肚 → 胸 → 肩（4 截面八棱柱，微鼓肚）
    ys = [hip, hip + (sh_y - hip) * 0.36, hip + (sh_y - hip) * 0.70, sh_y]
    tube(b, [(0.0, y, 0.0) for y in ys], list(zip(P["td"], P["tw"])),
         skin, seg=8, ref=(0.0, 0.0, 1.0),
         top=sh(skin, 1.04), bot=sh(skin, 0.88))

    # ---- 脖子（埋进头底与肩顶）
    tube(b, [(0.0, sh_y - 0.035, 0.0), (0.0, chin + 0.025, 0.004)],
         [(0.074, 0.080), (0.066, 0.072)], skin, seg=6,
         ref=(0.0, 0.0, 1.0), top=sh(skin, 1.02), bot=sh(skin, 0.90))

    # ---- 头：下巴窄、颅顶按球面收口（顶盖会被发壳整个盖住）
    head_pts, head_rad = [], []
    for (t, df, wf) in HEAD_PROFILE:
        head_pts.append((0.0, chin + t * hh, 0.004))
        head_rad.append((hd * df, hw * wf))
    tube(b, head_pts, head_rad, skin, seg=6, ref=(0.0, 0.0, 1.0),
         top=sh(skin, 1.05), bot=sh(skin, 0.86))

    eye_t = 0.34
    eye_y = chin + eye_t * hh
    eye_front = _head_radius(P, eye_t)[0]
    eye_hh = hh * 0.115
    eye_hw = hh * 0.112
    # ---- 眼睛：左右各一枚近圆大眼，根部埋进头体、露出 16 mm（有体积，不是贴片）
    for s in (-1.0, 1.0):
        disc_z(b, s * hw * 0.44, eye_y, eye_front - 0.040,
               eye_front + 0.016, eye_hh, eye_hw, C_EYE, seg=6)

    if detail >= 2:
        # ---- 嘴：贴面短横条（面片，不占体积）
        m_y = chin + 0.165 * hh
        m_f = _head_radius(P, 0.165)[0]
        b.plate(0.0, m_y, m_f + 0.010, hh * 0.080, 0.014,
                (0.0, 0.0, 1.0), sh(C_EYE, 1.10))
        # ---- 眼内高光：一小白片压在眼球前面，避免大黑眼读成「空洞」
        for s in (-1.0, 1.0):
            b.plate(s * hw * 0.44 - s * hh * 0.022,
                    eye_y + hh * 0.034, eye_front + 0.020,
                    hh * 0.015, hh * 0.017, (0.0, 0.0, 1.0),
                    sh(skin, 1.28))
        # ---- 耳朵：两侧圆耳（两截面钝锥，根部埋进头体，末端不收尖）
        for s in (-1.0, 1.0):
            tube(b, [(s * hw * 0.92, eye_y - hh * 0.02, -0.004),
                     (s * (hw * 0.92 + 0.040), eye_y - hh * 0.01, -0.012)],
                 [(0.046, 0.032), (0.032, 0.024)],
                 skin, seg=4, ref=(0.0, 0.0, 1.0), cap1=True)

    if detail >= 3:
        # ---- 眉 + 腮红：贴面面片（只在高细节档出现）
        for s in (-1.0, 1.0):
            b_y = eye_y + hh * 0.158
            b_f = _head_radius(P, eye_t + 0.12)[0]
            b.plate(s * hw * 0.42, b_y, b_f + 0.008, hh * 0.090, 0.014,
                    (0.0, 0.0, 1.0), hair, roll=s * 0.12)
            c_f = _head_radius(P, eye_t - 0.10)[0]
            b.plate(s * hw * 0.68, eye_y - hh * 0.10, c_f + 0.008,
                    hh * 0.075, hh * 0.045, (0.0, 0.0, 1.0),
                    sh(cloth, 1.22))

    # ---- 头发：整颗球壳（下缘前高后低），不再用悬空刘海
    hair_shell(b, P, chin, hh, hair,
               t0=_HAIR_SHORT if P["hair"] == "short" else _HAIR_T0)

    # ---- 手臂：肩 → 肘 → 腕，外张 8~10°（给穿衣留腋下余量）
    for s in (-1.0, 1.0):
        sx = s * P["arm_x"]
        r0, r1 = P["arm_r"]
        wr_y = P["hand_y"] + 0.055
        tube(b, [(sx, sh_y - 0.020, 0.0),
                 (sx + s * 0.034, sh_y - 0.190, 0.012),
                 (sx + s * 0.060, wr_y, 0.030)],
             [(r0, r0 * 0.96), (r1, r1 * 0.96), (r1 * 0.88, r1 * 0.90)],
             skin, seg=6, ref=(0.0, 0.0, 1.0),
             top=sh(skin, 1.03), bot=sh(skin, 0.88))
        # 手：连指短掌（4 棱方掌，娃娃手）
        wx = sx + s * 0.060
        tube(b, [(wx, wr_y, 0.030), (wx + s * 0.008, P["hand_y"] - 0.060, 0.042)],
             [(r1 * 0.90, r1 * 1.02), (r1 * 0.82, r1 * 1.10)],
             skin, seg=4, ref=(0.0, 0.0, 1.0),
             top=sh(skin, 1.02), bot=sh(skin, 0.90), cap1=True,
             cap1_col=sh(skin_d, 0.98))

    # ---- 腿：髋 → 膝 → 踝 → 脚踝接口，膝盖微前顶（侧面不再是一根直柱）
    for s in (-1.0, 1.0):
        x0 = s * P["leg_x"]
        x1 = s * P["foot_x"]
        r0, r1, r2 = P["leg_r"]
        tube(b, [(x0, hip + 0.035, 0.0),
                 (x0 * 1.02, hip * 0.60, 0.016),
                 (x1, hip * 0.22, 0.006),
                 (x1, 0.062, 0.0)],
             [(r0, r0), (r1, r1), (r2 * 1.05, r2 * 1.05), (r2 * 0.92, r2 * 0.92)],
             skin, seg=6, ref=(0.0, 0.0, 1.0),
             top=sh(skin, 1.02), bot=sh(skin, 0.84))
        # 脚：三段方截面（脚跟 → 脚背 → 脚趾），脚底严格 y=0
        boxy(b, [(x1, 0.048, -0.066), (x1, 0.040, 0.018), (x1, 0.030, 0.132)],
             [(0.048, 0.068), (0.040, 0.080), (0.030, 0.064)],
             skin, seg=4, ref=(0.0, 1.0, 0.0), cap0=True, cap1=True)

    # ---- 内裤：腰带环 + 裤身壳 + 两条裤口环 + 前兜鼓包（四个独立可见结构）
    waist = hip + (sh_y - hip) * 0.26
    wd = P["td"][1] + 0.024
    ww = P["tw"][1] + 0.024
    # 腰带：外扩更明显，形成能看出厚度的腰头
    tube(b, [(0.0, waist, 0.0), (0.0, waist + 0.052, 0.0)],
         [(wd + 0.007, ww + 0.007), (wd + 0.003, ww + 0.003)], cloth_d,
         seg=8, ref=(0.0, 0.0, 1.0),
         top=sh(cloth_d, 1.14), bot=sh(cloth_d, 0.88))
    # 裤身：上宽下收，底缘压到胯下形成裆部（两腿之间不能是空档）
    tube(b, [(0.0, waist + 0.004, 0.0),
             (0.0, hip + 0.040, 0.0),
             (0.0, hip - 0.022, 0.0)],
         [(wd + 0.002, ww + 0.002),
          (wd + 0.008, ww + 0.008),
          (wd - 0.012, ww - 0.016)], cloth, seg=8, ref=(0.0, 0.0, 1.0),
         top=sh(cloth, 1.10), bot=sh(cloth, 0.82))
    # 裤口：大腿根一圈窄包边（约 3.6 cm），贴着腿、不往外炸
    for s in (-1.0, 1.0):
        x = s * P["leg_x"]
        r0 = P["leg_r"][0]
        tube(b, [(x, hip - 0.048, 0.0), (x, hip - 0.012, 0.0)],
             [(r0 + 0.017, r0 + 0.017), (r0 + 0.015, r0 + 0.015)],
             cloth_d, seg=6, ref=(0.0, 0.0, 1.0),
             top=sh(cloth_d, 1.10), bot=sh(cloth_d, 0.94))
    # 前兜：裤裆正前方的扁鼓包（宽而矮），读成布料鼓起而不是补丁
    fz = P["td"][1]
    tube(b, [(0.0, hip + 0.014, fz - 0.010), (0.0, hip - 0.016, fz + 0.026)],
         [(0.058, 0.080), (0.046, 0.064)], sh(cloth, 1.06), seg=6,
         ref=(0.0, 1.0, 0.0), top=sh(cloth, 1.14), bot=sh(cloth, 0.90),
         cap1=True)

    return b, "qt_cute_human_" + key


# ══════════════════════════════════════════════════════════════════
# 动物
# ══════════════════════════════════════════════════════════════════
def _quad_legs(b, specs, col_a, col_b, hoof_col, seg=6):
    """四足共用的腿：髋 → 膝 → 踝 → 蹄底。specs=(x,z,y_hip,y_knee,r0,r1)。"""
    for (x, z, y_hip, y_knee, r0, r1) in specs:
        tube(b, [(x, y_hip, z), (x, y_knee, z + 0.010),
                 (x, 0.085, z + 0.004), (x, 0.0, z + 0.010)],
             [(r0, r0), (r0 * 0.82, r0 * 0.82),
              (r1, r1), (r1, r1)],
             col_a, seg=seg, cols=[col_a, col_a, hoof_col],
             ref=(1.0, 0.0, 0.0), cap0=True)


## 坐骑体量：概念阶段所有部件按「小件好调」的绝对尺寸画，出图/导出前统一放大。
## 1.42 让背高 1.05→1.49 m（1.58 m 人类跨坐后小腿能自然垂下），头顶 1.385→1.97 m，
## 体长 1.86→2.64 m——比马矮一点、比牛壮一点，仍是「圆背驮兽」而不是长腿坐骑。
MOUNT_SCALE = 1.42


def build_mount():
    """可骑乘大型驮兽：背高 ~1.49 m（缩放后），头顶 ~1.97 m，体长 ~2.64 m。

    剪影识别点：四条矮壮短腿（腿只占全高 35%）＋ 大圆桶身 ＋ 前伸大圆头。
    远看是一团「能骑的圆背」，不是马/骆驼那种长腿长颈。
    """
    fur, fur_d, fur_l = C_FUR, C_FUR_D, C_FUR_L
    dark = sh(C_FUR_D, 0.58)
    b = Q.QB()

    _quad_legs(b, [(-0.178, 0.355, 0.600, 0.290, 0.136, 0.079),
                   (0.178, 0.355, 0.600, 0.290, 0.136, 0.079),
                   (-0.186, -0.345, 0.592, 0.286, 0.130, 0.076),
                   (0.186, -0.345, 0.592, 0.286, 0.130, 0.076)],
               fur_d, fur, dark)

    # 躯干：大圆桶，背线平（可骑），腹线略垂；底缘压到 y≈0.48 让腿显短
    tube(b, [(0.0, 0.770, -0.620), (0.0, 0.770, -0.420),
             (0.0, 0.750, -0.050), (0.0, 0.755, 0.280),
             (0.0, 0.790, 0.480)],
         [(0.170, 0.185), (0.255, 0.285), (0.285, 0.310),
          (0.270, 0.292), (0.200, 0.220)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=fur_l, cap0=True, cap1=True)

    # 颈：短粗，从肩前上探
    tube(b, [(0.0, 0.850, 0.420), (0.0, 0.985, 0.520)],
         [(0.225, 0.215), (0.195, 0.185)],
         fur, seg=6, ref=(0.0, 1.0, 0.0), top=fur_d, bot=fur_l)

    # 头：大圆头（宽 0.54 m），比身体只小一圈
    tube(b, [(0.0, 1.060, 0.500), (0.0, 1.125, 0.665),
             (0.0, 1.100, 0.845), (0.0, 1.030, 0.955)],
         [(0.175, 0.185), (0.242, 0.270), (0.230, 0.255), (0.142, 0.160)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=fur_l, cap0=True, cap1=True)

    # 短吻 + 深色鼻头（末端钝、不外伸——细长尖吻在 3/4 视角读成「鸟喙」）
    tube(b, [(0.0, 1.020, 0.935), (0.0, 1.000, 1.010), (0.0, 0.988, 1.055)],
         [(0.118, 0.125), (0.104, 0.108), (0.086, 0.090)],
         fur_l, seg=6, ref=(0.0, 1.0, 0.0), cap1=True,
         cap1_col=sh(dark, 1.24))

    # 耳：短圆耳，向外上方（片状，不是圆柱——圆柱会读成「角」）
    for s in (-1.0, 1.0):
        tube(b, [(s * 0.120, 1.275, 0.660), (s * 0.168, 1.345, 0.665),
                 (s * 0.192, 1.385, 0.655)],
             [(0.038, 0.068), (0.032, 0.058), (0.014, 0.020)],
             fur_d, seg=4, ref=(0.0, 0.0, 1.0), cap1=True)

    # 前侧大眼 + 高光（朝前外 30°：正面与 3/4 都能读成眼睛）
    for s in (-1.0, 1.0):
        eye_pair(b, s, 0.150, 1.150, 0.880, 1.0, 0.60, 0.058, 0.050,
                 sh(C_FUR_L, 1.36), ln=0.125)

    # 短尾
    tube(b, [(0.0, 0.860, -0.600), (0.0, 0.790, -0.700), (0.0, 0.700, -0.735)],
         [(0.070, 0.064), (0.054, 0.048), (0.020, 0.018)],
         fur_d, seg=6, ref=(1.0, 0.0, 0.0), cap1=True)

    return _scale_all(b, MOUNT_SCALE), "qt_cute_mount"


def _scale_all(b, k):
    """整体等比放大（建模/Blender 坐标同比例，绕原点；脚底仍在 y=0 附近）。"""
    b.pos = [(p[0] * k, p[1] * k, p[2] * k) for p in b.pos]
    return b


def build_herb():
    """常见小型草食：耳尖 ~0.78 m，体长 ~0.62 m。

    剪影识别点：两只长耳 + 圆臀 + 四条可见短腿，远看先看到竖耳。
    """
    fur = Q.hexc("#9C8A6E")
    fur_d = sh(fur, 0.80)
    fur_l = sh(fur, 1.14)
    dark = sh(fur, 0.52)
    b = Q.QB()

    _quad_legs(b, [(-0.086, 0.150, 0.300, 0.150, 0.062, 0.052),
                   (0.086, 0.150, 0.300, 0.150, 0.062, 0.052),
                   (-0.090, -0.145, 0.295, 0.148, 0.060, 0.050),
                   (0.090, -0.145, 0.295, 0.148, 0.060, 0.050)],
               fur_d, fur, dark, seg=6)

    tube(b, [(0.0, 0.380, -0.265), (0.0, 0.395, -0.130),
             (0.0, 0.380, 0.090), (0.0, 0.400, 0.235)],
         [(0.150, 0.178), (0.185, 0.212), (0.175, 0.200), (0.132, 0.155)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=fur_l, cap0=True, cap1=True)

    # 颈：短，把头顶出去，不再和桶身糊成一团
    tube(b, [(0.0, 0.430, 0.190), (0.0, 0.490, 0.255)],
         [(0.120, 0.132), (0.112, 0.124)],
         fur, seg=6, ref=(0.0, 1.0, 0.0), top=fur_d, bot=fur_l)

    # 头：大圆头，稍前倾
    tube(b, [(0.0, 0.480, 0.200), (0.0, 0.520, 0.310),
             (0.0, 0.505, 0.420), (0.0, 0.462, 0.480)],
         [(0.132, 0.148), (0.176, 0.196), (0.158, 0.176), (0.092, 0.104)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=fur_l, cap0=True, cap1=True)

    # 长耳：三段微后弯，是整个剪影的第一识别点（片状：厚 6 cm、宽 15 cm）
    for s in (-1.0, 1.0):
        tube(b, [(s * 0.076, 0.585, 0.330), (s * 0.082, 0.690, 0.310),
                 (s * 0.088, 0.790, 0.286)],
             [(0.030, 0.074), (0.026, 0.064), (0.010, 0.020)],
             fur_d, seg=4, ref=(0.0, 0.0, 1.0), cap1=True)

    # 前侧眼 + 高光
    for s in (-1.0, 1.0):
        eye_pair(b, s, 0.100, 0.552, 0.360, 1.0, 0.65, 0.048, 0.041,
                 sh(fur_l, 1.30), ln=0.115, hl=0.022)

    # 鼻头
    disc_z(b, 0.0, 0.500, 0.450, 0.492, 0.020, 0.026, sh(dark, 1.30), seg=4)

    # 短圆尾
    tube(b, [(0.0, 0.430, -0.265), (0.0, 0.412, -0.340)],
         [(0.062, 0.058), (0.026, 0.024)], fur_l, seg=6,
         ref=(1.0, 0.0, 0.0), cap1=True)

    return b, "qt_cute_herb"


def build_carn():
    """常见小型肉食：耳尖 ~0.66 m，体长 ~0.66 m。

    剪影识别点：尖耳 + 短吻 + 粗大上翘尾，远看是「尖头顶 + 大尾巴」。
    """
    fur = Q.hexc("#7A6247")
    fur_d = sh(fur, 0.78)
    fur_l = sh(fur, 1.14)
    dark = sh(fur, 0.50)
    b = Q.QB()

    _quad_legs(b, [(-0.080, 0.155, 0.270, 0.140, 0.058, 0.049),
                   (0.080, 0.155, 0.270, 0.140, 0.058, 0.049),
                   (-0.082, -0.150, 0.265, 0.138, 0.056, 0.047),
                   (0.082, -0.150, 0.265, 0.138, 0.056, 0.047)],
               fur_d, fur, dark, seg=6)

    tube(b, [(0.0, 0.355, -0.300), (0.0, 0.375, -0.140),
             (0.0, 0.360, 0.070), (0.0, 0.378, 0.195)],
         [(0.130, 0.152), (0.168, 0.190), (0.158, 0.178), (0.126, 0.144)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=fur_l, cap0=True, cap1=True)

    # 头：大圆头，短吻，额头略宽
    tube(b, [(0.0, 0.440, 0.150), (0.0, 0.485, 0.270),
             (0.0, 0.470, 0.370), (0.0, 0.432, 0.425)],
         [(0.124, 0.140), (0.172, 0.190), (0.155, 0.170), (0.092, 0.100)],
         fur, seg=8, ref=(0.0, 1.0, 0.0),
         top=fur_d, bot=fur_l, cap0=True, cap1=True)

    # 短吻
    tube(b, [(0.0, 0.425, 0.405), (0.0, 0.412, 0.490)],
         [(0.084, 0.094), (0.056, 0.062)], fur_l, seg=6,
         ref=(0.0, 1.0, 0.0), cap1=True, cap1_col=sh(dark, 1.35))

    # 尖耳：三角，基部宽、末端收尖（片状，厚 6 cm、宽 11 cm）
    for s in (-1.0, 1.0):
        tube(b, [(s * 0.086, 0.545, 0.280), (s * 0.100, 0.615, 0.268),
                 (s * 0.110, 0.680, 0.252)],
             [(0.030, 0.056), (0.024, 0.044), (0.006, 0.007)],
             fur_d, seg=4, ref=(0.0, 0.0, 1.0), cap1=True)

    # 前侧眼 + 高光
    for s in (-1.0, 1.0):
        eye_pair(b, s, 0.092, 0.512, 0.300, 1.0, 0.62, 0.046, 0.039,
                 sh(fur_l, 1.30), ln=0.120, hl=0.021)

    # 粗大上翘尾：基部粗、中段最粗、末端钝圆并继续向后（末端不能再折回躯干，
    # 折回会在 3/4 视角读成「背上长了一根角」）
    tube(b, [(0.0, 0.390, -0.290), (0.0, 0.445, -0.405),
             (0.0, 0.478, -0.510), (0.0, 0.442, -0.582)],
         [(0.056, 0.053), (0.080, 0.076), (0.066, 0.062), (0.028, 0.026)],
         fur_d, seg=6, ref=(1.0, 0.0, 0.0), cap1=True,
         cap1_col=sh(fur_l, 1.20))

    return b, "qt_cute_carn"


# ══════════════════════════════════════════════════════════════════
# 块面化变体（Minecraft 形态语言 → A/B 对比，不覆盖正式 8 件）
# ══════════════════════════════════════════════════════════════════
# 学什么：
#   * 块面化 = 少量大平面表达体积，倒角代替棱边收圆；
#   * 轴向对齐 = 躯干/四肢是明确的柱与块，不做斜切与外张；
#   * 比例夸张 = 大头大眼短肢，情绪靠少量色块；
#   * 剪影优先 = 只靠轮廓区分人与三种动物。
# 不学：像素贴图（本项目无贴图）、无描边（我们的软描边必须保留）。
def _sect(hd, hw, ch):
    """截面多边形（u=进深, v=半宽）。ch>0 给 45° 倒角八边形，否则矩形。"""
    c = max(0.0, min(ch, hd * 0.94, hw * 0.94))
    if c <= 1e-6:
        return [(hd, hw), (-hd, hw), (-hd, -hw), (hd, -hw)]
    return [(hd, hw - c), (hd - c, hw), (-hd + c, hw), (-hd, hw - c),
            (-hd, -hw + c), (-hd + c, -hw), (hd - c, -hw), (hd, -hw + c)]


def _pquad(b, p0, p1, p2, p3, col, top=None, bot=None):
    """块面件统一写面：法线按四点实时求，受光公式与 tube 一致。"""
    ux, uy, uz = p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]
    wx, wy, wz = p3[0] - p0[0], p3[1] - p0[1], p3[2] - p0[2]
    nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
    L = math.sqrt(nx * nx + ny * ny + nz * nz) or 1e-9
    n = (nx / L, ny / L, nz / L)
    cc = col
    if top is not None and n[1] > 0.52:
        cc = top
    elif bot is not None and n[1] < -0.52:
        cc = bot
    d = n[0] * _CH_LIGHT[0] + n[1] * _CH_LIGHT[1] + n[2] * _CH_LIGHT[2]
    b.quad(b.v(*p0), b.v(*p1), b.v(*p2), b.v(*p3), sh(cc, 0.94 + 0.32 * d))


def _cap_pts(b, pts, col, flip=False, k=0.94):
    """八边形/矩形封盖：四个一面，纯 quad 不产生三角。"""
    idx = list(range(len(pts)))
    while len(idx) > 4:
        pp = [pts[i] for i in idx[:4]]
        if flip:
            _pquad(b, pp[3], pp[2], pp[1], pp[0], sh(col, k))
        else:
            _pquad(b, pp[0], pp[1], pp[2], pp[3], sh(col, k))
        idx = [idx[3]] + idx[4:] + [idx[0]]
    pp = [pts[i] for i in idx]
    if flip:
        _pquad(b, pp[3], pp[2], pp[1], pp[0], sh(col, k))
    else:
        _pquad(b, pp[0], pp[1], pp[2], pp[3], sh(col, k))


def prism(b, rows, col, ch=0.0, top=None, bot=None, cap_k=0.94):
    """由下到上的块面扫掠：rows=[(y, cx, cz, 半深, 半宽), ...]。"""
    rp = []
    for (y, cx, cz, hd, hw) in rows:
        rp.append([(cx + vv, y, cz + uu) for (uu, vv) in _sect(hd, hw, ch)])
    seg = len(rp[0])
    for i in range(len(rp) - 1):
        lo, hi = rp[i], rp[i + 1]
        for k in range(seg):
            j = (k + 1) % seg
            _pquad(b, lo[k], lo[j], hi[j], hi[k], col, top, bot)
    _cap_pts(b, rp[0], col, True, cap_k)
    _cap_pts(b, rp[-1], col, False, cap_k)


def bebox(b, cx, cy, cz, hw, hh, hd, col, ch=0.0, bevel=0.0, top=None, bot=None):
    """倒角方体（块面主力件）；bevel>0 时上下各收一圈，倒角是可见的。"""
    if bevel <= 1e-6:
        rows = [(cy - hh, cx, cz, hd, hw), (cy + hh, cx, cz, hd, hw)]
    else:
        k = 1.0 - min(0.42, bevel / max(hw, hd, 1e-6))
        rows = [(cy - hh, cx, cz, hd * k, hw * k),
                (cy - hh + bevel, cx, cz, hd, hw),
                (cy + hh - bevel, cx, cz, hd, hw),
                (cy + hh, cx, cz, hd * k, hw * k)]
    prism(b, rows, col, ch=ch, top=top, bot=bot)


def _front_at(rows, y):
    """按头/身的截面行插值出某个高度上的正面进深，贴脸件不悬空。"""
    rs = sorted(rows, key=lambda r: r[0])
    if y <= rs[0][0]:
        return rs[0][3]
    for i in range(len(rs) - 1):
        y0, y1 = rs[i][0], rs[i + 1][0]
        if y0 <= y <= y1:
            k = (y - y0) / (y1 - y0) if y1 > y0 else 0.0
            return rs[i][3] + (rs[i + 1][3] - rs[i][3]) * k
    return rs[-1][3]


# —— 人类：ch 越大越方；lv=3 时 ch=0，纯方体 ————————————————
_CH_HUMAN = {1: 0.048, 2: 0.082, 3: 0.0}
_CH_BODY = {1: 0.042, 2: 0.070, 3: 0.0}


def _blocky_hair(b, chin, hh, hd, hw, col, lv):
    """块面发：顶盖 + 后脑 + 两鬓 + 齐刘海。全部平底，没有发梢尖角。"""
    pad = 0.010 if lv < 3 else 0.014
    top = chin + hh
    hem = chin + hh * (0.52 if lv < 3 else 0.50)
    if lv >= 3:
        # 方块档：直上直下的发壳，平顶
        rows = [(hem, 0.0, 0.004, hd + pad, hw + pad),
                (top + 0.014, 0.0, 0.004, hd + pad, hw + pad)]
    elif lv == 1:
        # 轻度：四行缓收，保留一点圆顶
        rows = [(hem, 0.0, 0.004, hd + pad, hw + pad),
                (top - 0.085, 0.0, 0.004, hd * 0.99 + pad, hw * 1.00 + pad),
                (top - 0.014, 0.0, 0.004, hd * 0.86 + pad, hw * 0.88 + pad),
                (top + 0.012, 0.0, 0.004, hd * 0.56 + pad, hw * 0.58 + pad)]
    else:
        # 中度：两段收口，顶面是一块平的大面
        rows = [(hem, 0.0, 0.004, hd + pad, hw + pad),
                (top - 0.012, 0.0, 0.004, hd * 0.96 + pad, hw * 0.97 + pad),
                (top + 0.012, 0.0, 0.004, hd * 0.80 + pad, hw * 0.82 + pad)]
    ch = 0.030 if lv == 1 else (0.055 if lv == 2 else 0.0)
    prism(b, rows, col, ch=ch, top=sh(col, 1.06), bot=sh(col, 0.92))
    # 后脑：贴后颈一整块，下探到下巴附近
    bebox(b, 0.0, chin + hh * 0.46, -hd * 0.62, hw * 0.90 + pad, hh * 0.27,
          hd * 0.38, col, ch=0.0, top=sh(col, 0.99), bot=sh(col, 0.86))
    # 两鬓：不做独立竖板——一块外凸薄板会在侧光下变成一条浮空的浅色刀片，
    # 也让「鬓角」读成两撮毛。发壳自身的前缘就是鬓线，底边平齐无尖角。


def build_human_blocky(key="b", level=2, detail=2, name=None, outfit=None):
    """块面化人类基础体：与 B 档同比例，只改形态语言。

    detail: 1=只有眼/嘴（省面） 2=+眼高光+耳（正式档） 3=+眉+鼻（近景更满）
    outfit: None=裸体基础体；"tunic"/"cape"=额外套一层同轴外壳，仅用于换装穿模校验，
            产物写 ab 目录，不进正式 8 件。
    """
    P = HUMAN_VARIANTS[key]
    H, hh = P["H"], P["head_h"]
    chin = H - hh
    hd, hw = P["head_d"], P["head_w"]
    hip, sh_y = P["hip"], P["shoulder"]
    skin, skin_d = C_SKIN, C_SKIN_D
    hair = C_HAIR
    cloth, cloth_d = C_CLOTH, C_CLOTH_D
    lv = level
    b = Q.QB()

    # ---- 头：1=五段微收 / 2=三段方体 / 3=一段纯方体
    if lv == 1:
        head_rows = [(chin, 0, 0.004, hd * 0.48, hw * 0.50),
                     (chin + hh * 0.20, 0, 0.004, hd * 0.94, hw * 0.95),
                     (chin + hh * 0.58, 0, 0.004, hd, hw),
                     (H - 0.012, 0, 0.004, hd * 0.74, hw * 0.76)]
    elif lv == 2:
        head_rows = [(chin, 0, 0.004, hd * 0.58, hw * 0.62),
                     (chin + hh * 0.20, 0, 0.004, hd, hw),
                     (H - 0.030, 0, 0.004, hd * 0.94, hw * 0.95)]
    else:
        # 方块档：头直接压进肩里 4 cm，不留颈柱 → 没有「黑脖子」缝
        head_rows = [(chin - 0.040, 0, 0.004, hd, hw), (H, 0, 0.004, hd, hw)]
    prism(b, head_rows, skin, ch=_CH_HUMAN[lv],
          top=sh(skin, 1.05), bot=sh(skin, 0.86))

    # ---- 五官：方块眼 + 小高光 + 方嘴，眼窝有一点点厚度（近看不空）
    eye_y = chin + hh * 0.33
    z_eye = _front_at(head_rows, eye_y) + 0.004
    ew, eh = (0.112, 0.120) if lv < 3 else (0.118, 0.124)
    for s in (-1.0, 1.0):
        ex = s * hw * 0.42
        b.plate(ex, eye_y, z_eye + 0.004, ew, eh, (0.0, 0.0, 1.0), C_EYE)
        if detail >= 2:
            # 高光只占眼的 28%，压在眼内上角：读作「一个小亮点」，不是半个白眼
            b.plate(ex - s * ew * 0.24, eye_y + eh * 0.24, z_eye + 0.008,
                    0.032, 0.030, (0.0, 0.0, 1.0), sh(skin, 1.55))
    # 嘴：抬到下巴斜切面之上并往外顶 8 mm，否则压在斜面上 z-fight（正脸看不到）；
    # 0.19hh 离倒角只有 2 cm，近景会和下巴暗面糊成一块，所以再抬到 0.215hh
    m_y = chin + hh * 0.215
    b.plate(0.0, m_y, _front_at(head_rows, m_y) + 0.008,
            0.086, 0.024, (0.0, 0.0, 1.0), sh(C_HAIR, 0.86))
    if detail >= 3:
        # 眉：眼上沿一道细方条；鼻：眼下的小方柱。只在 hi 档出现，正脸近景不空。
        for s in (-1.0, 1.0):
            b.plate(s * hw * 0.42, eye_y + eh * 0.72, z_eye + 0.006,
                    0.078, 0.018, (0.0, 0.0, 1.0), sh(C_HAIR, 0.86))
        n_y = eye_y - 0.062
        bebox(b, 0.0, n_y, _front_at(head_rows, n_y) + 0.012,
              0.020, 0.030, 0.020, sh(skin, 1.06), ch=0.0,
              top=sh(skin, 1.12), bot=sh(skin, 0.92))
    # 耳：贴下颌的小方块（放在鬓角下缘之下，否则会被鬓角遮成一条浮空的竖条）
    if detail >= 2:
        for s in (-1.0, 1.0):
            bebox(b, s * (hw * 0.97 + 0.014), chin + hh * 0.22, 0.020,
                  0.020, 0.026, 0.020, skin, ch=0.0)

    _blocky_hair(b, chin, hh, hd, hw, hair, lv)

    # ---- 躯干：方体，肩最宽、腰略收（绑骨时肩点好找，胸口没有横缝）
    td, tw = P["td"], P["tw"]
    hip_w, chest_w = tw[0], tw[2]
    if lv == 1:
        t_rows = [(hip, 0, 0, td[0], hip_w),
                  (hip + (sh_y - hip) * 0.55, 0, 0, td[1],
                   (hip_w + chest_w) * 0.5),
                  (sh_y, 0, 0, td[2], chest_w)]
    elif lv == 2:
        t_rows = [(hip, 0, 0, td[0], hip_w),
                  (hip + (sh_y - hip) * 0.62, 0, 0, td[1], hip_w + 0.014),
                  (sh_y, 0, 0, td[2], chest_w)]
    else:
        t_rows = [(hip - 0.012, 0, 0, 0.148, hip_w),
                  (sh_y, 0, 0, 0.150, chest_w)]
    prism(b, t_rows, skin, ch=_CH_BODY[lv], top=sh(skin, 1.04), bot=sh(skin, 0.88))

    # 脖子：塞进肩顶与头底（方块档不用颈柱，头自己压进肩里）
    if lv < 3:
        bebox(b, 0.0, (sh_y - 0.020 + chin + 0.030) * 0.5, 0.0,
              0.068, (chin + 0.030 - sh_y + 0.020) * 0.5 + 0.010, 0.062, skin, ch=0.0)

    # ---- 手臂：竖直方柱，内侧与躯干留 2.0 cm 缝（剪影上能看出「臂」，也给上衣
    #      外壳留 6 mm 净空——1.4 cm 缝会被 1.4 cm 的袖子外壳贴住），
    #      顶端埋进肩内 1.2 cm（转肩不开口）；缝宽固定，绑骨时按轴对齐摆动
    for s in (-1.0, 1.0):
        aw, ad = (0.056, 0.056) if lv < 3 else (0.060, 0.060)
        ax = s * (chest_w + 0.020 + aw)
        y_top = sh_y + 0.012
        y_wr = P["hand_y"] + 0.075
        if lv == 1:
            a_rows = [(y_wr, ax, 0.004, ad * 0.92, aw * 0.94),
                      (y_top, ax, 0.0, ad, aw)]
        else:
            a_rows = [(y_wr, ax, 0.004, ad, aw), (y_top, ax, 0.0, ad, aw)]
        prism(b, a_rows, skin, ch=(0.014 if lv < 3 else 0.0),
              top=sh(skin, 1.03), bot=sh(skin, 0.88))
        # 手：比腕口略粗一圈并压一档色，方块语言里靠这个体量差读出手
        bebox(b, ax, P["hand_y"] + 0.020, 0.012, aw * 1.14, 0.055, ad * 1.14,
              sh(skin, 0.96), ch=0.0, top=sh(skin, 1.02), bot=sh(skin, 0.90))
        # 拇指：贴手的前外侧面凸一小块，3/4 与近景能读出手的朝向
        bebox(b, ax - s * aw * 0.46, P["hand_y"] + 0.042, 0.012 + ad * 1.14 + 0.008,
              0.020, 0.026, 0.016, sh(skin, 0.94), ch=0.0)

    # ---- 腿：竖直方柱 + 方脚（脚底严格 y=0）
    for s in (-1.0, 1.0):
        lx = s * P["leg_x"]
        lw, ld = (0.068, 0.070) if lv < 3 else (0.072, 0.074)
        prism(b, [(0.060, lx, 0.004, ld * 0.94, lw * 0.94),
                  (hip + 0.045, lx, 0.0, ld, lw)],
              skin, ch=(0.014 if lv < 3 else 0.0),
              top=sh(skin, 1.02), bot=sh(skin, 0.86))
        # 脚掌（后段）+ 两个脚趾块（前段）：正面看有趾缝，近景不空
        bebox(b, lx * 1.12, 0.030, 0.024, 0.072, 0.030, 0.084, skin, ch=0.0,
              top=sh(skin, 1.02), bot=sh(skin, 0.88))
        for t in (-1.0, 1.0):
            bebox(b, lx * 1.12 + t * 0.036, 0.026, 0.124, 0.032, 0.026, 0.022,
                  sh(skin, 0.97), ch=0.0,
                  top=sh(skin, 1.04), bot=sh(skin, 0.88))

    # ---- 内裤：一条同色短裤 + 深色裤口（同轴外壳，换装沿用这条）
    waist = hip + 0.046
    ww = hip_w + 0.008
    wd = td[0] + 0.008
    ch_c = 0.030 if lv < 3 else 0.0
    prism(b, [(hip - 0.045, 0, 0, wd - 0.004, ww - 0.004),
              (waist + 0.004, 0, 0, wd, ww)],
          cloth, ch=ch_c, top=sh(cloth, 1.12), bot=sh(cloth, 0.84))
    for s in (-1.0, 1.0):
        bebox(b, s * P["leg_x"], hip - 0.060, 0.008, 0.085, 0.030, 0.088,
              cloth_d, ch=0.0, top=sh(cloth_d, 1.10), bot=sh(cloth_d, 0.94))

    if outfit:
        _add_outfit(b, P, t_rows, lv, outfit)

    return b, name or ("ab_qt_cute_human_l%d" % lv)


def _add_outfit(b, P, t_rows, lv, kind):
    """换装穿模校验用的同轴外壳（只写 ab 目录，不是正式资产）。

    tunic：躯干外套 = 躯干同一组截面统一 +1.4 cm；短袖 = 上臂 +1.4 cm。
           臂缝已放到 2.0 cm，所以袖子与臂之间净空 6 mm。
    cape：披风 = 躯干背后 +2.2 cm 的三段薄板，从肩下到髋下，下摆外扩。
    """
    hip, sh_y = P["hip"], P["shoulder"]
    td, tw = P["td"], P["tw"]
    if kind == "tunic":
        rows = [(hip - 0.030, 0, 0, td[0] + 0.014, tw[0] + 0.014),
                (hip + (sh_y - hip) * 0.55, 0, 0, td[1] + 0.014,
                 tw[0] + (tw[2] - tw[0]) * 0.55 + 0.014),
                (sh_y + 0.006, 0, 0, td[2] + 0.014, tw[2] + 0.014)]
        prism(b, rows, C_CLOTH, ch=_CH_BODY[lv],
              top=sh(C_CLOTH, 1.12), bot=sh(C_CLOTH, 0.86))
        for s in (-1.0, 1.0):
            aw = 0.056
            ax = s * (tw[2] + 0.020 + aw)
            bebox(b, ax, sh_y + 0.012 - 0.075, 0.0, aw + 0.014, 0.070,
                  aw + 0.014, sh(C_CLOTH, 1.04), ch=0.0)
    else:
        z = -(td[2] + 0.022)
        rows = [(hip - 0.240, 0, z, 0.010, tw[2] * 1.30),
                (hip + 0.100, 0, z - 0.006, 0.012, tw[2] * 1.12),
                (sh_y + 0.004, 0, z + 0.010, 0.014, tw[2] * 0.94)]
        prism(b, rows, C_CLOTH_D, ch=0.0,
              top=sh(C_CLOTH_D, 1.10), bot=sh(C_CLOTH_D, 0.84))


# —— 动物：同一套块面语言，各自的剪影识别点必须保住 ————————
def build_mount_blocky(level=2, name=None):
    """可骑乘驮兽：方背可骑 + 四根分得开的方柱腿 + 方头短吻。"""
    lv = level
    fur, fur_d, fur_l = C_FUR, C_FUR_D, C_FUR_L
    dark = sh(C_FUR_D, 0.58)
    ch = {1: 0.055, 2: 0.090, 3: 0.0}[lv]
    ch_s = {1: 0.020, 2: 0.038, 3: 0.0}[lv]
    b = Q.QB()

    # 腿：前腿间距 0.42、腿宽 0.17 → 正面净距 25 cm，不再并成一柱
    # 腿用纯方柱（Minecraft 式），预算全留给方背与方头；腿与体同色，只把蹄压深
    for (x, z) in ((-0.210, 0.350), (0.210, 0.350),
                   (-0.215, -0.345), (0.215, -0.345)):
        bebox(b, x, 0.285, z, 0.085, 0.285, 0.085, fur, ch=0.0)
        # 蹄冠：蹄上一圈浅色窄带，近景把「腿柱-蹄」分成两段
        bebox(b, x, 0.112, z, 0.089, 0.018, 0.089, sh(fur, 1.10), ch=0.0)
        bebox(b, x, 0.048, z, 0.092, 0.048, 0.092, dark, ch=0.0,
              top=sh(dark, 1.10), bot=sh(dark, 0.90))

    # 躯干：方背（顶面平，可骑），底缘抬高让腿显得更长
    bebox(b, 0.0, 0.730, -0.060, 0.300, 0.230, 0.545, fur, ch=ch, bevel=0.045,
          top=sh(fur, 1.16), bot=sh(fur, 0.74))
    # 颈：抬起来才像坐骑（正投影里能看到一段颈柱）；不再单挂一块胸板（会在
    # 体前留一道竖缝 + 一团投影，近景读成黑围兜）
    bebox(b, 0.0, 1.005, 0.515, 0.175, 0.115, 0.165, fur, ch=0.0,
          top=sh(fur, 1.14), bot=sh(fur, 0.74))
    # 头：倒角方头，眼落在正面上（前期放在 45° 倒角面上，正脸读成贴纸翘边）
    head_front = 0.735 + 0.235
    bebox(b, 0.0, 1.245, 0.735, 0.248, 0.150, 0.235, fur,
          ch=(0.090 if lv < 3 else 0.0), bevel=0.035,
          top=sh(fur, 1.16), bot=sh(fur, 0.74))
    bebox(b, 0.0, 1.185, 0.965, 0.100, 0.062, 0.062, fur_l, ch=0.0)
    b.plate(0.0, 1.190, 1.030, 0.075, 0.042, (0.0, 0.0, 1.0), sh(dark, 1.24))
    # 耳：方片
    for s in (-1.0, 1.0):
        bebox(b, s * 0.148, 1.408, 0.720, 0.062, 0.058, 0.042, fur_d, ch=0.0)
    # 眼：正面靠外（留出外侧倒角），正脸与 3/4 都能读成眼睛
    for s in (-1.0, 1.0):
        ex = s * (0.112 if lv < 3 else 0.122)
        b.plate(ex, 1.255, head_front + 0.004, 0.090, 0.090,
                (0.0, 0.0, 1.0), C_EYE)
        b.plate(ex - s * 0.020, 1.272, head_front + 0.008,
                0.030, 0.028, (0.0, 0.0, 1.0), sh(C_FUR_L, 1.55))
    # 尾
    b.beam((0.0, 0.760, -0.590), (0.0, 0.660, -0.720), 0.052, fur_d)

    return _scale_all(b, MOUNT_SCALE), name or ("ab_qt_cute_mount_l%d" % lv)


def build_herb_blocky(level=2, name=None):
    """草食：剪影第一识别点是两根竖直长耳，块面化后仍然竖着。"""
    lv = level
    fur = Q.hexc("#9C8A6E")
    fur_d = sh(fur, 0.80)
    fur_l = sh(fur, 1.14)
    dark = sh(fur, 0.52)
    ch = {1: 0.028, 2: 0.048, 3: 0.0}[lv]
    b = Q.QB()

    for (x, z) in ((-0.098, 0.150), (0.098, 0.150),
                   (-0.100, -0.145), (0.100, -0.145)):
        bebox(b, x, 0.155, z, 0.042, 0.155, 0.042, fur_d, ch=0.0)
        bebox(b, x, 0.018, z, 0.046, 0.018, 0.046, dark, ch=0.0,
              top=sh(dark, 1.08), bot=sh(dark, 0.90))
        # 前趾：蹄前探出一小块，近景能看出脚掌朝向
        bebox(b, x, 0.014, z + 0.050, 0.034, 0.014, 0.020, sh(dark, 1.06),
              ch=0.0, top=sh(dark, 1.14), bot=sh(dark, 0.90))
    bebox(b, 0.0, 0.395, -0.020, 0.172, 0.115, 0.245, fur, ch=ch, bevel=0.040,
          top=sh(fur, 1.16), bot=sh(fur, 0.74))
    head_front = 0.320 + 0.140
    bebox(b, 0.0, 0.505, 0.320, 0.158, 0.130, 0.140, fur, ch=ch, bevel=0.035,
          top=sh(fur, 1.16), bot=sh(fur, 0.74))
    bebox(b, 0.0, 0.478, 0.478, 0.072, 0.055, 0.042, fur_l, ch=0.0)
    b.plate(0.0, 0.486, head_front + 0.040, 0.052, 0.030,
            (0.0, 0.0, 1.0), sh(dark, 1.30))
    # 长耳：竖直方板，顶端平切（不做尖角）
    for s in (-1.0, 1.0):
        bebox(b, s * 0.080, 0.700, 0.330, 0.040, 0.125, 0.028, fur_d, ch=0.0)
    # 眼：正面靠外
    for s in (-1.0, 1.0):
        b.plate(s * 0.105, 0.548, head_front + 0.003, 0.062, 0.068,
                (0.0, 0.0, 1.0), C_EYE)
        b.plate(s * 0.105 - s * 0.012, 0.560, head_front + 0.007, 0.022, 0.022,
                (0.0, 0.0, 1.0), sh(fur_l, 1.30))
    # 短尾
    b.beam((0.0, 0.430, -0.255), (0.0, 0.412, -0.345), 0.050, fur_l)

    return b, name or ("ab_qt_cute_herb_l%d" % lv)


def build_carn_blocky(level=2, name=None):
    """肉食：尖耳 + 短吻 + 粗大上翘尾，块面化后耳朵用楔形保住尖。"""
    lv = level
    fur = Q.hexc("#7A6247")
    fur_d = sh(fur, 0.78)
    fur_l = sh(fur, 1.14)
    dark = sh(fur, 0.50)
    ch = {1: 0.026, 2: 0.045, 3: 0.0}[lv]
    b = Q.QB()

    for (x, z) in ((-0.082, 0.155), (0.082, 0.155),
                   (-0.084, -0.150), (0.084, -0.150)):
        bebox(b, x, 0.140, z, 0.040, 0.140, 0.040, fur_d, ch=0.0)
        bebox(b, x, 0.016, z, 0.044, 0.016, 0.044, dark, ch=0.0,
              top=sh(dark, 1.08), bot=sh(dark, 0.90))
        # 爪：掌前探出的深色小尖块，近景读作爪而不是一块方墩
        bebox(b, x, 0.012, z + 0.048, 0.032, 0.012, 0.018, sh(dark, 1.18),
              ch=0.0, top=sh(dark, 1.26), bot=sh(dark, 0.90))
    bebox(b, 0.0, 0.365, -0.045, 0.168, 0.115, 0.235, fur, ch=ch, bevel=0.038,
          top=sh(fur, 1.16), bot=sh(fur, 0.74))
    head_front = 0.275 + 0.135
    bebox(b, 0.0, 0.475, 0.275, 0.155, 0.120, 0.135, fur, ch=ch, bevel=0.032,
          top=sh(fur, 1.16), bot=sh(fur, 0.74))
    bebox(b, 0.0, 0.442, 0.445, 0.075, 0.058, 0.048, fur_l, ch=0.0)
    b.plate(0.0, 0.452, head_front + 0.048, 0.058, 0.032,
            (0.0, 0.0, 1.0), sh(dark, 1.35))
    # 尖耳：四棱楔形收尖（方块语言里用楔形表达尖角）
    for s in (-1.0, 1.0):
        prism(b, [(0.540, s * 0.092, 0.288, 0.042, 0.056),
                  (0.700, s * 0.102, 0.272, 0.008, 0.009)], fur_d, ch=0.0)
    for s in (-1.0, 1.0):
        b.plate(s * 0.100, 0.508, head_front + 0.003, 0.058, 0.062,
                (0.0, 0.0, 1.0), C_EYE)
        b.plate(s * 0.100 - s * 0.011, 0.520, head_front + 0.007, 0.020, 0.020,
                (0.0, 0.0, 1.0), sh(fur_l, 1.30))
    # 粗大上翘尾：两段方梁，末端钝
    b.beam((0.0, 0.400, -0.275), (0.0, 0.470, -0.470), 0.058, fur_d)
    b.beam((0.0, 0.470, -0.470), (0.0, 0.500, -0.590), 0.034, sh(fur_l, 1.15))

    return b, name or ("ab_qt_cute_carn_l%d" % lv)


# ══════════════════════════════════════════════════════════════════
# 构建 / 导出
# ══════════════════════════════════════════════════════════════════
def clear_scene():
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete()
    for me in list(bpy.data.meshes):
        if me.users == 0:
            bpy.data.meshes.remove(me)


# 正式 8 件 = 块面化「中度」档（lv2, ch 0.082/0.070）。轻度/方块只作为 ab 变体，
# 不进 assets/char_cute 根目录、不接世界。
BLOCKY_LEVEL = 2

BUILDERS = {
    "human_a": lambda: build_human_blocky("a", BLOCKY_LEVEL, detail=2,
                                          name="qt_cute_human_a"),
    "human_b": lambda: build_human_blocky("b", BLOCKY_LEVEL, detail=2,
                                          name="qt_cute_human_b"),
    "human_c": lambda: build_human_blocky("c", BLOCKY_LEVEL, detail=2,
                                          name="qt_cute_human_c"),
    "human_b_lo": lambda: build_human_blocky("b", BLOCKY_LEVEL, detail=1,
                                             name="qt_cute_human_b_lo"),
    "human_b_hi": lambda: build_human_blocky("b", BLOCKY_LEVEL, detail=3,
                                             name="qt_cute_human_b_hi"),
    "mount": lambda: build_mount_blocky(BLOCKY_LEVEL, name="qt_cute_mount"),
    "herb": lambda: build_herb_blocky(BLOCKY_LEVEL, name="qt_cute_herb"),
    "carn": lambda: build_carn_blocky(BLOCKY_LEVEL, name="qt_cute_carn"),
}


def _report(key, b, name):
    qn = len(b.q)
    mn = [min(p[i] for p in b.pos) for i in range(3)]
    mx = [max(p[i] for p in b.pos) for i in range(3)]
    cx = (mn[0] + mx[0]) * 0.5
    cz = -((mn[1] + mx[1]) * 0.5)   # 建模 z = -Blender y
    print(f"[build] {key:11s} quads={qn:4d} tris={qn*2:4d} verts={len(b.pos):5d} "
          f"size=({mx[0]-mn[0]:.2f},{mx[2]-mn[2]:.2f},{mx[1]-mn[1]:.2f}) "
          f"y=[{mn[2]:.3f},{mx[2]:.3f}] center_xz=({cx:+.3f},{cz:+.3f})")


def main():
    clear_scene()
    mat = Q.qmat("QuadVCOL", rough=0.94)

    # ---- 块面化 A/B 变体：只写 ab 子目录，不覆盖正式 8 件
    if BLOCKY:
        os.makedirs(AB_DIR, exist_ok=True)
        made = {}
        for lv in (1, 2, 3):
            for key, fn in (("human", lambda: build_human_blocky("b", lv)),
                            ("mount", lambda: build_mount_blocky(lv)),
                            ("herb", lambda: build_herb_blocky(lv)),
                            ("carn", lambda: build_carn_blocky(lv))):
                b, name = fn()
                _report("%s_l%d" % (key, lv), b, name)
                made[name] = b
        # 换装外壳校验件：同样只写 ab，不进正式 8 件
        for kind in ("tunic", "cape"):
            b, _ = build_human_blocky("b", BLOCKY_LEVEL, detail=2, outfit=kind)
            nm = "ab_qt_cute_human_l2_" + kind
            _report("human_" + kind, b, nm)
            made[nm] = b
        for name, b in made.items():
            ob = Q.build(name, b, mat)
            glb = os.path.join(AB_DIR, name + ".glb")
            ok = Q.export_glb(glb, [ob])
            size = os.path.getsize(glb) if os.path.exists(glb) else 0
            print(f"[export] {glb} ok={ok} bytes={size}")
        print(f"[done] blocky variants={len(made)} dir={AB_DIR}")
        return

    made = {}
    for key, fn in BUILDERS.items():
        if ONLY and key not in ONLY:
            continue
        b, name = fn()
        ob = Q.build(name, b, mat)
        qn = len(b.q)
        mn = [min(p[i] for p in b.pos) for i in range(3)]
        mx = [max(p[i] for p in b.pos) for i in range(3)]
        cx = (mn[0] + mx[0]) * 0.5
        cz = -((mn[1] + mx[1]) * 0.5)   # 建模 z = -Blender y
        print(f"[build] {key:11s} quads={qn:4d} tris={qn*2:4d} verts={len(b.pos):5d} "
              f"size=({mx[0]-mn[0]:.2f},{mx[2]-mn[2]:.2f},{mx[1]-mn[1]:.2f}) "
              f"y=[{mn[2]:.3f},{mx[2]:.3f}] center_xz=({cx:+.3f},{cz:+.3f})")
        made[key] = (name, ob)

    for key, (name, ob) in made.items():
        glb = os.path.join(EXPORT_DIR, name + ".glb")
        ok = Q.export_glb(glb, [ob])
        size = os.path.getsize(glb) if os.path.exists(glb) else 0
        print(f"[export] {glb} ok={ok} bytes={size}")

    if not NO_RENDER:
        _render_sheets(made)

    print(f"[done] assets={len(made)} dir={EXPORT_DIR}")


# ══════════════════════════════════════════════════════════════════
# 概念对比图（正交 3/4 视角，直接同屏比轮廓）
# ══════════════════════════════════════════════════════════════════
def _clear_helpers():
    for o in list(bpy.data.objects):
        if o.name.startswith(("Cam", "Key", "Fill", "PrevGround", "LBL_")):
            bpy.data.objects.remove(o, do_unlink=True)


_LABEL_FONT = None


def _cjk_font():
    """概念图标注用中文字体；取不到就退回英文标签，不让出图失败。"""
    global _LABEL_FONT
    if _LABEL_FONT is not None:
        return _LABEL_FONT or None
    for p in (r"C:\Windows\Fonts\msyh.ttc", r"C:\Windows\Fonts\simhei.ttf",
              r"C:\Windows\Fonts\msyhbd.ttc"):
        if os.path.exists(p):
            try:
                _LABEL_FONT = bpy.data.fonts.load(p)
                return _LABEL_FONT
            except Exception:
                continue
    _LABEL_FONT = False
    return None


def _render_lineup(path, objs, labels=None, res=(2400, 1200), yaw=24.0,
                   pitch=8.0, pad=1.16):
    sc = bpy.context.scene
    _clear_helpers()
    bpy.context.view_layer.update()

    mn = [1e9] * 3
    mx = [-1e9] * 3
    for o in objs:
        om = o.matrix_world
        for v in o.data.vertices:
            w = om @ v.co
            for i in range(3):
                mn[i] = min(mn[i], w[i])
                mx[i] = max(mx[i], w[i])
    ctr = Vector(((mn[0] + mx[0]) * 0.5, (mn[1] + mx[1]) * 0.5,
                  (mn[2] + mx[2]) * 0.5))

    cam_data = bpy.data.cameras.new("Cam")
    cam_data.type = 'ORTHO'
    cam_data.clip_end = 300.0
    cam = bpy.data.objects.new("Cam", cam_data)
    sc.collection.objects.link(cam)
    sc.camera = cam

    el = math.radians(pitch)
    ang = math.radians(yaw)
    d = Vector((math.cos(el) * math.sin(ang),
                -math.cos(el) * math.cos(ang),
                math.sin(el)))
    cam.location = ctr + d * 60.0
    cam.rotation_euler = (ctr - cam.location).to_track_quat('-Z', 'Y').to_euler()
    bpy.context.view_layer.update()

    quat = (ctr - cam.location).to_track_quat('-Z', 'Y')
    right = quat @ Vector((1.0, 0.0, 0.0))
    up = quat @ Vector((0.0, 1.0, 0.0))
    ext_r = [0.0, 0.0]
    ext_u = [0.0, 0.0]
    for o in objs:
        om = o.matrix_world
        for v in o.data.vertices:
            w = om @ v.co - ctr
            pr = w.dot(right)
            pu = w.dot(up)
            ext_r[0] = min(ext_r[0], pr)
            ext_r[1] = max(ext_r[1], pr)
            ext_u[0] = min(ext_u[0], pu)
            ext_u[1] = max(ext_u[1], pu)
    w_r = ext_r[1] - ext_r[0]
    w_u = ext_u[1] - ext_u[0]
    aspect = float(res[0]) / float(res[1])
    cam_data.ortho_scale = max(w_r * pad, w_u * aspect * pad)

    # 标注：每件头顶一行字，钉在相机平面里（正交下深度不影响大小）
    if labels:
        fwd = (ctr - cam.location).normalized()
        vis_v = cam_data.ortho_scale / aspect
        ts = cam_data.ortho_scale * 0.030
        font = _cjk_font()
        lm = bpy.data.materials.get("CharLabel")
        if lm is None:
            lm = bpy.data.materials.new("CharLabel")
            lm.use_nodes = True
            lb = lm.node_tree.nodes["Principled BSDF"]
            lb.inputs["Base Color"].default_value = (0.045, 0.045, 0.05, 1.0)
            lb.inputs["Roughness"].default_value = 1.0
        for o, (cn, en) in zip(objs, labels):
            txt = cn if font else en
            if not txt:
                continue
            om = o.matrix_world
            prs, pus = [], []
            for v in o.data.vertices:
                w = om @ v.co - ctr
                prs.append(w.dot(right))
                pus.append(w.dot(up))
            pr = (min(prs) + max(prs)) * 0.5
            pu = max(pus) + ts * 1.30
            pu = min(pu, vis_v * 0.5 - ts * 0.65)
            cu = bpy.data.curves.new("LBL_" + txt, type='FONT')
            cu.body = txt
            cu.size = ts
            cu.align_x = 'CENTER'
            cu.align_y = 'CENTER'
            if font:
                cu.font = font
            cu.materials.append(lm)
            tob = bpy.data.objects.new("LBL_" + txt, cu)
            sc.collection.objects.link(tob)
            tob.location = ctr + right * pr + up * pu - fwd * 3.0
            tob.rotation_euler = cam.rotation_euler

    # 灯光：主光 + 冷补光（与六视图取证同一思路）
    sd = bpy.data.lights.new("Key", type='SUN')
    sd.energy = 3.3
    sd.angle = math.radians(3.0)
    so = bpy.data.objects.new("Key", sd)
    sc.collection.objects.link(so)
    so.rotation_euler = (math.radians(52), 0, math.radians(34))

    fd = bpy.data.lights.new("Fill", type='SUN')
    fd.energy = 1.15
    fd.angle = math.radians(50.0)
    fo = bpy.data.objects.new("Fill", fd)
    sc.collection.objects.link(fo)
    fo.rotation_euler = (math.radians(-48), 0, math.radians(-128))

    w = bpy.data.worlds.get("CharWorld")
    if w is None:
        w = bpy.data.worlds.new("CharWorld")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.44, 0.47, 0.50, 1.0)
    bg.inputs[1].default_value = 1.0

    bpy.ops.mesh.primitive_plane_add(
        size=max(w_r, w_u) * 6.0,
        location=(ctr.x, ctr.y, mn[2] - 0.006))
    gp = bpy.context.object
    gp.name = "PrevGround"
    gm = bpy.data.materials.get("CharGround")
    if gm is None:
        gm = bpy.data.materials.new("CharGround")
        gm.use_nodes = True
        gb = gm.node_tree.nodes["Principled BSDF"]
        gb.inputs["Base Color"].default_value = (0.29, 0.32, 0.28, 1.0)
        gb.inputs["Roughness"].default_value = 1.0
    gp.data.materials.append(gm)

    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = 'PNG'
    for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE", "CYCLES"):
        try:
            sc.render.engine = eng
            break
        except Exception:
            continue
    try:
        sc.eevee.taa_render_samples = 32
    except Exception:
        pass
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    print("[shot] " + path)


def _place(objs, spacing, axis="x"):
    """并排摆放。axis="x" 用于正面/3/4（横向不挡），"z" 用于正侧视
    （侧视沿 X 摆会全部叠在一条线上，必须沿进深轴分散）。"""
    for i, o in enumerate(objs):
        o.location.x = i * spacing if axis == "x" else 0.0
        o.location.y = i * spacing if axis == "z" else 0.0
        o.hide_render = False


LABELS = {
    "human_a": ("A 团子 2.4头身", "A 2.4H"),
    "human_b": ("B 标准 2.85头身", "B 2.85H"),
    "human_c": ("C 少年 3.3头身", "C 3.3H"),
    "human_b_lo": ("B 低细节", "B-LO"),
    "human_b_hi": ("B 高细节", "B-HI"),
    "mount": ("大型 可骑乘", "MOUNT"),
    "herb": ("小型 草食", "HERB"),
    "carn": ("小型 肉食", "CARN"),
}


def _render_sheets(made):
    h_keys = ["human_a", "human_b", "human_c", "human_b_lo", "human_b_hi"]
    h_objs, h_lbl = [], []
    for k in h_keys:
        if k in made:
            name, ob = made[k]
            ob.data.name = name
            h_objs.append(ob)
            h_lbl.append(LABELS[k])
    a_objs, a_lbl = [], []
    for k in ("mount", "herb", "carn"):
        if k in made:
            a_objs.append(made[k][1])
            a_lbl.append(LABELS[k])

    for o in a_objs:
        o.hide_render = True
    if h_objs:
        _place(h_objs, 1.25, "x")
        _render_lineup(os.path.join(SHOT_DIR, "concept_humans_34.png"),
                       h_objs, h_lbl)
        _render_lineup(os.path.join(SHOT_DIR, "concept_humans_front.png"),
                       h_objs, h_lbl, yaw=0.0, pitch=3.0)
        _place(h_objs, 1.15, "z")
        _render_lineup(os.path.join(SHOT_DIR, "concept_humans_side.png"),
                       h_objs, h_lbl, yaw=89.0, pitch=4.0)
        for o in h_objs:
            o.location.x = 0.0
            o.location.y = 0.0
    if a_objs:
        for o in h_objs:
            o.hide_render = True
        _place(a_objs, 1.62, "x")
        _render_lineup(os.path.join(SHOT_DIR, "concept_animals_34.png"),
                       a_objs, a_lbl)
        _render_lineup(os.path.join(SHOT_DIR, "concept_animals_front.png"),
                       a_objs, a_lbl, yaw=0.0, pitch=3.0)
        _place(a_objs, 1.90, "z")
        _render_lineup(os.path.join(SHOT_DIR, "concept_animals_side.png"),
                       a_objs, a_lbl, yaw=89.0, pitch=4.0)


main()
