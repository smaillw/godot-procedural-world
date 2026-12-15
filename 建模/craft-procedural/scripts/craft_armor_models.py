"""护甲部件生成器（2026-12-15）。

背景：装备系统里 9 件工具/武器早有 craft_*.glb，24 件护甲（6 部位 × 4 档）
此前只有角色身上的程序化甲片（cartoon_survivor.gd 的 _build_*_armor）和
item_icon.gd 的矢量图标，没有独立 3D 资产。本脚本补这 24 件。

口径（与 quad / craft 两条产线一致）：
  * 纯四边形、逐面顶点色、平直着色、无贴图（UV 是导出器带的空属性，材质只用顶点色）；
  * 模型坐标 = 角色模型空间：Y 向上、原点在脚底、+Z 为正前，导出转 glTF Y-up；
  * 每件 GLB 的原点放在该部位的挂点（见 armor_contract_20261215.md），
    局部坐标就是「挂点 → 几何」的偏移，挂载时只需要平移，不用旋转/缩放；
  * 同部位 4 档共用同一个包络：共有核心件定包络，档位细节只在包络内做，
    换档不跳位（实测偏差逐档打在 [build] 行里）。

色板：只取仓库里已有的条目，不新增
  * 主体/收边 = cartoon_survivor.gd 的 ARMOR_TIERS（角色身上那套甲片色）
  * 高光/点缀 = item_db.gd 各档 palette[2]
  * 绳带     = cartoon_survivor.gd 的 ROPE

运行：
  blender --background --factory-startup --python craft_armor_models.py -- --all \
      --outdir <godot>/assets/craft --icondir <godot>/assets/icons/craft \
      --prevdir <repo>/craft-procedural/previews/equipment_20261215
  blender ... -- --only head,body --tiers straw,iron --icons --preview
  blender ... -- --verify        # GLB 重导入校验，写 equipment_validate_20261215.json
"""
import json
import math
import os
import sys

import bpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import craft_models as CM  # noqa: E402  同产线：复用 QB / 图标相机 / 预览

Q = CM.Q
TAU = math.pi * 2.0

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    return CM.arg(name, default)


ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
OUTDIR = arg("--outdir", os.path.normpath(os.path.join(ROOT, "..", "godot", "assets", "craft")))
ICONDIR = arg("--icondir", os.path.normpath(os.path.join(ROOT, "..", "godot", "assets", "icons", "craft")))
PREVDIR = arg("--prevdir", os.path.join(ROOT, "previews", "equipment_20261215"))
ONLY = [x.strip() for x in arg("--only", "").split(",") if x.strip()]
TIER_ONLY = [x.strip() for x in arg("--tiers", "").split(",") if x.strip()]
DO_ICONS = "--icons" in ARGS
DO_PREVIEW = "--preview" in ARGS
DO_VERIFY = "--verify" in ARGS

for d in (OUTDIR, ICONDIR, PREVDIR):
    os.makedirs(d, exist_ok=True)


# ================================================================ 色板
def srgb(c):
    """sRGB → 线性（和 quad_lib.hexc 同一条换算，导出顶点色口径一致）。"""
    return tuple((x / 12.92) if x <= 0.04045 else (((x + 0.055) / 1.055) ** 2.4) for x in c)


# 四档：body/trim/accent 全部来自既有条目，见文件头「色板」。
PALETTE = {
    "straw": {
        "body": srgb((0.47, 0.40, 0.245)),     # ARMOR_TIERS.straw.main
        "trim": srgb((0.29, 0.23, 0.135)),     # ARMOR_TIERS.straw.dark
        "accent": srgb((0.82, 0.75, 0.52)),    # item_db straw_hood palette[2]
        "rope": srgb((0.52, 0.43, 0.30)),      # cartoon_survivor.ROPE
    },
    "hide": {
        "body": srgb((0.34, 0.215, 0.13)),     # ARMOR_TIERS.hide.main
        "trim": srgb((0.18, 0.105, 0.065)),    # ARMOR_TIERS.hide.dark
        "accent": srgb((0.70, 0.51, 0.34)),    # item_db hide_hood palette[2]
        "rope": srgb((0.52, 0.43, 0.30)),
    },
    "iron": {
        "body": srgb((0.26, 0.29, 0.33)),      # ARMOR_TIERS.iron.main
        "trim": srgb((0.15, 0.17, 0.20)),      # ARMOR_TIERS.iron.dark
        "accent": srgb((0.74, 0.78, 0.83)),    # item_db iron_vest palette[2]
        "rope": srgb((0.52, 0.43, 0.30)),
    },
    "obsidian": {
        "body": srgb((0.095, 0.09, 0.125)),    # ARMOR_TIERS.obsidian.main
        "trim": srgb((0.19, 0.18, 0.25)),      # ARMOR_TIERS.obsidian.dark（玻璃亮边）
        "accent": srgb((0.55, 0.42, 0.70)),    # item_db obsidian palette[2]
        "rope": srgb((0.52, 0.43, 0.30)),
    },
}

# 部位顺序 = tools.gd 的 ARMOR_SLOTS（头/身/肩/臂/腰/腿）
SLOT_ORDER = ["head", "body", "shoulders", "arms", "belt", "legs"]
TIERS = ["straw", "hide", "iron", "obsidian"]

# 挂点（角色模型空间，米）：来自 cartoon_survivor.gd 的节点常数
#   pelvis = HIP_Y 0.575；head = CHIN_Y 1.105 + z 0.030；肩线 = pelvis + SHOULDER_LOCAL_Y 0.425；
#   肘线 = 肩线沿手臂轴 0.255；全部按静止姿势（躯干 2.5°、手臂外张 9°/前压 4°）算过。
ANCHOR = {
    "head": (0.000, 1.105, 0.030),
    "body": (0.000, 0.575, 0.000),
    "shoulders": (0.000, 0.999, 0.023),
    "arms": (0.000, 0.749, 0.044),
    "belt": (0.000, 0.575, 0.000),
    "legs": (0.000, 0.575, 0.000),
}


# ================================================================ 图元
def _nrm(p0, p1, p2):
    ux, uy, uz = p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]
    vx, vy, vz = p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2]
    return (uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx)


def _mul(c, k):
    return (min(1.0, c[0] * k), min(1.0, c[1] * k), min(1.0, c[2] * k))


def tone(n):
    """明度三档（+ 背光/侧面两档）：光从前上方来，和四边产线同一套语言。"""
    l = math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]) or 1.0
    ny, nz = n[1] / l, n[2] / l
    if ny > 0.55:
        return 1.16
    if ny < -0.55:
        return 0.56
    if nz > 0.55:
        return 1.06
    if nz < -0.55:
        return 0.74
    return 0.90


def q(b, pts, col, ref=None, k=None):
    """加一个四边形，按 ref 自动翻绕序（保证朝外），逐面取明度。"""
    p0, p1, p2, p3 = pts
    n = _nrm(p0, p1, p2)
    if ref is not None and (n[0] * ref[0] + n[1] * ref[1] + n[2] * ref[2]) < 0.0:
        p0, p1, p2, p3 = p0, p3, p2, p1
        n = _nrm(p0, p1, p2)
    b.quad(b.v(*p0), b.v(*p1), b.v(*p2), b.v(*p3), _mul(col, tone(n) if k is None else k))


def _ring_pts(rings, angs, shrink=0.0):
    out = []
    for (y, rx, rzf, rzb, cz) in rings:
        row = []
        for a in angs:
            s, c = math.sin(a), math.cos(a)
            rz = rzf if s >= 0.0 else rzb
            row.append((c * max(rx - shrink, 0.004), y,
                        cz + s * max(rz - shrink, 0.004)))
        out.append(row)
    return out


def _arc_angs(n, a0, a1, closed):
    if closed:
        return [a0 + TAU * i / n for i in range(n)]
    return [a0 + (a1 - a0) * i / n for i in range(n + 1)]


def shell(b, rings, n, col, trim, thick=0.012, a0=0.0, a1=TAU, inner_k=0.46, inner=True):
    """带厚度的环壳：外壁 + 内壁 + 上下沿。rings=[(y, rx, 前深, 后深, cz)]。

    inner=False 时只出外壁（细节箍/薄带用它，省一半面）。
    a0/a1 不满圈时自动补两端侧封，用来做后颈披片 / 半圈领口。
    """
    closed = abs((a1 - a0) - TAU) < 1e-6
    angs = _arc_angs(n, a0, a1, closed)
    m = len(angs) if closed else len(angs) - 1
    O = _ring_pts(rings, angs)
    I = _ring_pts(rings, angs, thick)
    for i in range(len(rings) - 1):
        for j in range(m):
            j2 = (j + 1) % len(angs) if closed else j + 1
            mx = (O[i][j][0] + O[i][j2][0]) * 0.5
            mz = (O[i][j][2] + O[i][j2][2]) * 0.5
            q(b, [O[i][j], O[i][j2], O[i + 1][j2], O[i + 1][j]], col, ref=(mx, 0.0, mz))
            if inner:
                q(b, [I[i][j], I[i][j2], I[i + 1][j2], I[i + 1][j]],
                  _mul(col, inner_k), ref=(-mx, 0.0, -mz), k=1.0)
    if inner:
        for j in range(m):
            j2 = (j + 1) % len(angs) if closed else j + 1
            q(b, [O[-1][j], O[-1][j2], I[-1][j2], I[-1][j]], trim, ref=(0.0, 1.0, 0.0))
            q(b, [O[0][j], O[0][j2], I[0][j2], I[0][j]], trim, ref=(0.0, -1.0, 0.0))
    else:
        # 单层带：上下沿各收 1/3 圈，读「压在壳上的凸箍」而不是一条贴纸
        for j in range(m):
            j2 = (j + 1) % len(angs) if closed else j + 1
            q(b, [O[0][j], O[0][j2], O[1][j2], O[1][j]], _mul(col, 0.78), ref=(0.0, 1.0, 0.0), k=1.0)
            q(b, [O[-1][j], O[-1][j2], O[-2][j2], O[-2][j]],
              _mul(col, 0.70), ref=(0.0, -1.0, 0.0), k=1.0)
    if not closed:
        for idx in (0, len(angs) - 1):
            a = angs[idx]
            sgn = -1.0 if idx == 0 else 1.0
            ref = (-math.sin(a) * sgn, 0.0, math.cos(a) * sgn)
            for i in range(len(rings) - 1):
                q(b, [O[i][idx], O[i + 1][idx], I[i + 1][idx], I[i][idx]], trim, ref=ref)


def _frame(u):
    up = (0.0, 1.0, 0.0) if abs(u[1]) < 0.95 else (0.0, 0.0, 1.0)
    t = (up[1] * u[2] - up[2] * u[1], up[2] * u[0] - up[0] * u[2],
         up[0] * u[1] - up[1] * u[0])
    tl = math.sqrt(sum(c * c for c in t)) or 1.0
    t = (t[0] / tl, t[1] / tl, t[2] / tl)
    s = (u[1] * t[2] - u[2] * t[1], u[2] * t[0] - u[0] * t[2], u[0] * t[1] - u[1] * t[0])
    return t, s


def tube(b, o, u, prof, n, col, trim, thick=0.010, inner_k=0.46, phase=0.0,
         inner=True, a0=0.0, a1=TAU):
    """沿任意轴 u 的截面管：prof=[(t, rx, rz)]，t 是沿轴的距离（米）。

    手臂/腿甲要跟着静止姿势的外张角，所以不能用竖直 shell；
    a0/a1 不满圈时（护肩内侧开口）自动补两端侧封。
    """
    t, s = _frame(u)
    closed = abs((a1 - a0) - TAU) < 1e-6
    if closed:
        angs = [a0 + TAU * i / n for i in range(n)]
    else:
        angs = [a0 + (a1 - a0) * i / n for i in range(n + 1)]
    m = len(angs) if closed else len(angs) - 1
    O, I = [], []
    for (tt, rx, rz) in prof:
        cx = o[0] + u[0] * tt
        cy = o[1] + u[1] * tt
        cz = o[2] + u[2] * tt
        ro, ri = [], []
        for a in angs:
            ca, sa = math.cos(a), math.sin(a)
            for (dst, rr_x, rr_z) in ((ro, rx, rz),
                                      (ri, max(rx - thick, 0.004), max(rz - thick, 0.004))):
                dst.append((cx + t[0] * ca * rr_x + s[0] * sa * rr_z,
                            cy + t[1] * ca * rr_x + s[1] * sa * rr_z,
                            cz + t[2] * ca * rr_x + s[2] * sa * rr_z))
        O.append(ro)
        I.append(ri)
    for i in range(len(prof) - 1):
        for j in range(m):
            j2 = (j + 1) % len(angs) if closed else j + 1
            am = 0.5 * (angs[j] + angs[j2])
            ref = (t[0] * math.cos(am) + s[0] * math.sin(am),
                   t[1] * math.cos(am) + s[1] * math.sin(am),
                   t[2] * math.cos(am) + s[2] * math.sin(am))
            q(b, [O[i][j], O[i][j2], O[i + 1][j2], O[i + 1][j]], col, ref=ref)
            if inner:
                q(b, [I[i][j], I[i][j2], I[i + 1][j2], I[i + 1][j]],
                  _mul(col, inner_k), ref=(-ref[0], -ref[1], -ref[2]), k=1.0)
    if inner:
        for j in range(m):
            j2 = (j + 1) % len(angs) if closed else j + 1
            q(b, [O[0][j], O[0][j2], I[0][j2], I[0][j]], trim, ref=(-u[0], -u[1], -u[2]))
            q(b, [O[-1][j], O[-1][j2], I[-1][j2], I[-1][j]], trim, ref=u)
        if not closed:
            for idx in (0, len(angs) - 1):
                am = angs[idx]
                sgn = -1.0 if idx == 0 else 1.0
                ref = (-math.sin(am) * sgn * t[0] + math.cos(am) * sgn * s[0],
                       -math.sin(am) * sgn * t[1] + math.cos(am) * sgn * s[1],
                       -math.sin(am) * sgn * t[2] + math.cos(am) * sgn * s[2])
                for i in range(len(prof) - 1):
                    q(b, [O[i][idx], O[i + 1][idx], I[i + 1][idx], I[i][idx]], trim, ref=ref)


def hoop(b, rings, n, col, a0=0.0, a1=TAU):
    """单层凸箍（无内壁）：detail 用，2n 个面。rings 至少 3 圈，中间那圈最鼓。"""
    closed = abs((a1 - a0) - TAU) < 1e-6
    angs = _arc_angs(n, a0, a1, closed)
    m = len(angs) if closed else len(angs) - 1
    O = _ring_pts(rings, angs)
    for i in range(len(rings) - 1):
        for j in range(m):
            j2 = (j + 1) % len(angs) if closed else j + 1
            mx = (O[i][j][0] + O[i][j2][0]) * 0.5
            mz = (O[i][j][2] + O[i][j2][2]) * 0.5
            q(b, [O[i][j], O[i][j2], O[i + 1][j2], O[i + 1][j]], col, ref=(mx, 0.0, mz))


def tube_hoop(b, o, u, prof, n, col, phase=0.0, a0=0.0, a1=TAU):
    """单层凸箍（沿任意轴）：prof 至少 3 圈。"""
    tube(b, o, u, prof, n, col, col, thick=0.0, phase=phase, inner=False, a0=a0, a1=a1)


def facet(b, c, hw, hh, thick, col, trim, rot=math.radians(45.0)):
    """菱形嵌片（铁鳞/黑曜石棱面）：正面菱形 + 四条斜面 + 背面。"""
    cx, cy, cz = c
    co, si = math.cos(rot), math.sin(rot)
    out, back = [], []
    for sx, sy in ((1, 0), (0, 1), (-1, 0), (0, -1)):
        dx = sx * hw * co - sy * hh * si
        dy = sx * hw * si + sy * hh * co
        out.append((cx + dx, cy + dy, cz + thick * 0.5))
        back.append((cx + dx * 0.62, cy + dy * 0.62, cz - thick * 0.5))
    q(b, out, col, ref=(0.0, 0.0, 1.0), k=1.12)
    for i in range(4):
        j = (i + 1) % 4
        mx = (out[i][0] + out[j][0]) * 0.5 - cx
        my = (out[i][1] + out[j][1]) * 0.5 - cy
        q(b, [out[i], out[j], back[j], back[i]], trim, ref=(mx, my, 0.0), k=0.95)
    q(b, back[::-1], trim, ref=(0.0, 0.0, -1.0), k=0.9)


def rivet(b, p, r, col):
    CM.boxc(b, p[0], p[1], p[2], r * 2.0, r * 2.0, r * 2.0, col)


def rod(b, p0, p1, hw, col):
    CM.beam(b, p0, p1, hw, col)


def box(b, c, sx, sy, sz, col):
    CM.boxc(b, c[0], c[1], c[2], sx, sy, sz, col)


# ================================================================ 头（挂点 = 颈/头枢轴）
def build_head(b, tier, P):
    n = 10
    # 共有核心：风帽（只包后脑与两侧，正面留脸）+ 眉线以上的盔壳 + 眉箍 + 顶盖。
    # 头像的眼睛在头局部 y≈0.256，所以正面下沿必须停在 0.26 以上，不能盖住脸。
    hood = [
        (0.075, 0.226, 0.170, 0.188, 0.000),
        (0.140, 0.238, 0.180, 0.198, 0.000),
        (0.210, 0.246, 0.186, 0.204, 0.000),
        (0.272, 0.250, 0.190, 0.206, 0.000),
    ]
    shell(b, hood, 8, P["body"], P["trim"], thick=0.012,
          a0=math.radians(140), a1=math.radians(400))
    dome = [
        (0.268, 0.250, 0.190, 0.206, 0.000),
        (0.306, 0.252, 0.192, 0.207, 0.000),
        (0.358, 0.236, 0.178, 0.192, -0.002),
        (0.408, 0.192, 0.146, 0.156, -0.004),
        (0.444, 0.112, 0.088, 0.094, -0.006),
        (0.466, 0.046, 0.036, 0.040, -0.008),
    ]
    shell(b, dome, n, P["body"], P["trim"], thick=0.014)
    # 眉箍：盖住风帽与盔壳的接缝，同时是「帽子压在眉上」的那圈
    shell(b, [(0.254, 0.252, 0.192, 0.206, 0.0),
              (0.284, 0.254, 0.194, 0.208, 0.0)], n, P["trim"], P["trim"], thick=0.010)
    box(b, (0.0, 0.472, -0.008), 0.086, 0.022, 0.066, P["body"])

    if tier == "straw":
        # 草编：一圈草檐 + 两道编织箍 + 檐下短穗 + 顶草卷
        hoop(b, [(0.266, 0.252, 0.192, 0.206, 0.0),
                 (0.276, 0.256, 0.196, 0.210, 0.0),
                 (0.288, 0.250, 0.190, 0.204, 0.0)], n, P["body"], a0=0.0, a1=TAU)
        hoop(b, [(0.332, 0.236, 0.178, 0.192, -0.002),
                 (0.340, 0.240, 0.182, 0.196, -0.002),
                 (0.348, 0.235, 0.177, 0.191, -0.002)], n, _mul(P["body"], 1.32))
        hoop(b, [(0.398, 0.196, 0.150, 0.160, -0.004),
                 (0.406, 0.200, 0.154, 0.164, -0.004),
                 (0.414, 0.195, 0.149, 0.159, -0.004)], n, _mul(P["body"], 1.32))
        for i in range(8):
            a = TAU * (i + 0.5) / 8.0
            if math.sin(a) > 0.72:      # 正面留脸，不做檐穗
                continue
            box(b, (math.cos(a) * 0.234, 0.240, math.sin(a) * 0.188),
                0.030, 0.036, 0.030, P["accent"])
        box(b, (0.0, 0.474, -0.008), 0.092, 0.028, 0.070, P["accent"])

    elif tier == "hide":
        # 兽皮：颈口毛圈 + 两侧护耳垂片 + 后披毛边 + 顶部毛簇
        shell(b, [(0.080, 0.234, 0.176, 0.192, 0.0),
                  (0.138, 0.246, 0.186, 0.202, 0.0)], 8, P["body"], P["trim"],
              thick=0.018, a0=math.radians(188), a1=math.radians(352))
        for i in range(7):
            a = math.radians(196.0 + 22.0 * i)
            box(b, (math.cos(a) * 0.230, 0.100, math.sin(a) * 0.186),
                0.032, 0.044, 0.030, P["trim"])
        for sx in (-1.0, 1.0):
            box(b, (0.240 * sx, 0.190, 0.050), 0.018, 0.116, 0.104, P["body"])
            box(b, (0.240 * sx, 0.236, 0.058), 0.014, 0.028, 0.070, P["accent"])
            box(b, (0.242 * sx, 0.130, 0.060), 0.010, 0.030, 0.040, P["trim"])
        for i in range(3):
            box(b, (-0.030 + 0.030 * i, 0.470, -0.010), 0.024, 0.030, 0.030, P["accent"])

    elif tier == "iron":
        # 铁：前后向顶脊 + 护鼻 + 两侧护颊 + 眉箍铆钉
        rod(b, (0.0, 0.462, -0.086), (0.0, 0.470, 0.058), 0.013, P["trim"])
        box(b, (0.0, 0.404, -0.020), 0.028, 0.062, 0.150, P["trim"])
        box(b, (0.0, 0.226, 0.184), 0.042, 0.128, 0.020, P["body"])
        for sx in (-1.0, 1.0):
            box(b, (0.234 * sx, 0.196, 0.048), 0.026, 0.140, 0.116, P["body"])
            box(b, (0.246 * sx, 0.196, 0.048), 0.010, 0.070, 0.040, P["trim"])
        for i in range(6):
            a = TAU * (i + 0.5) / 6.0
            rivet(b, (math.cos(a) * 0.246, 0.268, math.sin(a) * 0.178), 0.007, P["accent"])
        box(b, (0.0, 0.472, -0.010), 0.050, 0.024, 0.110, P["trim"])

    else:  # obsidian
        # 黑曜石：两块前棱面 + 后棱面 + 顶脊 + 眉箍亮边
        for sx in (-1.0, 1.0):
            facet(b, (0.104 * sx, 0.344, 0.178), 0.058, 0.080, 0.014,
                  P["body"], P["trim"], math.radians(45))
        facet(b, (0.0, 0.320, -0.192), 0.066, 0.090, 0.014, P["body"], P["trim"], math.radians(45))
        rod(b, (0.0, 0.458, -0.080), (0.0, 0.466, 0.054), 0.015, P["trim"])
        rod(b, (0.0, 0.464, -0.058), (0.0, 0.470, 0.038), 0.007, P["accent"])
        hoop(b, [(0.256, 0.253, 0.193, 0.207, 0.0),
                 (0.264, 0.256, 0.196, 0.210, 0.0),
                 (0.272, 0.253, 0.193, 0.207, 0.0)], n, P["accent"])
        box(b, (0.0, 0.472, -0.010), 0.070, 0.026, 0.086, P["trim"])


# ================================================================ 身（挂点 = 躯干根）
def build_body(b, tier, P):
    n = 10
    core = [
        (0.045, 0.196, 0.156, 0.148, 0.004),
        (0.105, 0.206, 0.166, 0.150, 0.004),
        (0.190, 0.196, 0.148, 0.138, 0.002),
        (0.265, 0.184, 0.126, 0.120, 0.000),
        (0.330, 0.190, 0.136, 0.124, 0.004),
        (0.400, 0.196, 0.142, 0.128, 0.006),
        (0.455, 0.176, 0.120, 0.116, 0.006),
        (0.496, 0.112, 0.080, 0.080, 0.008),
    ]
    shell(b, core, n, P["body"], P["trim"], thick=0.014)
    # 过肩带：两段折线拱过肩顶，贴着壳走（之前是两根横杠，读成提手）
    for sx in (-1.0, 1.0):
        x = 0.104 * sx
        rod(b, (x, 0.432, 0.126), (x, 0.514, 0.014), 0.016, P["trim"])
        rod(b, (x, 0.514, 0.014), (x, 0.432, -0.116), 0.016, P["trim"])

    if tier == "straw":
        # 三道横织带 + 下摆草穗
        for y, rx, rzf, rzb in ((0.136, 0.204, 0.164, 0.146),
                                (0.222, 0.190, 0.140, 0.132),
                                (0.308, 0.188, 0.134, 0.122)):
            hoop(b, [(y - 0.010, rx, rzf, rzb, 0.002),
                     (y, rx + 0.002, rzf + 0.002, rzb + 0.002, 0.002),
                     (y + 0.010, rx, rzf, rzb, 0.002)], n, _mul(P["body"], 1.32))
        for i in range(8):
            a = TAU * (i + 0.5) / 8.0
            if abs(math.cos(a)) > 0.85:      # 两侧臂洞不挂穗
                continue
            box(b, (math.cos(a) * 0.186, 0.066, 0.003 + math.sin(a) * 0.146),
                0.026, 0.042, 0.026, P["accent"])
        outline = (0.0, 0.494, 0.086)
        box(b, outline, 0.090, 0.022, 0.024, _mul(P["body"], 1.32))

    elif tier == "hide":
        # 毛领 + 斜挎皮条 + 前后下摆皮片
        shell(b, [(0.436, 0.156, 0.118, 0.114, 0.004),
                  (0.498, 0.136, 0.098, 0.096, 0.008)], 8, P["body"], P["trim"], thick=0.020)
        rod(b, (-0.128, 0.448, 0.124), (0.128, 0.150, 0.136), 0.014, P["trim"])
        box(b, (0.0, 0.086, 0.158), 0.240, 0.074, 0.020, P["body"])
        box(b, (0.0, 0.072, -0.136), 0.250, 0.050, 0.020, P["body"])
        for i in range(5):
            rivet(b, (-0.100 + 0.050 * i, 0.128, 0.158), 0.006, P["accent"])
        box(b, (0.0, 0.494, 0.086), 0.086, 0.024, 0.022, _mul(P["body"], 1.32))

    elif tier == "iron":
        # 三道竖缝 + 护喉圈 + 龙骨 + 下摆鳞排 + 铆钉
        for i in range(3):
            box(b, (-0.070 + 0.070 * i, 0.250, 0.150), 0.018, 0.300, 0.016, P["trim"])
        shell(b, [(0.448, 0.146, 0.108, 0.104, 0.004),
                  (0.498, 0.124, 0.090, 0.088, 0.008)], 8, P["trim"], P["trim"], thick=0.010)
        rod(b, (0.0, 0.404, 0.146), (0.0, 0.096, 0.150), 0.011, P["trim"])
        hoop(b, [(0.044, 0.197, 0.157, 0.149, 0.004),
                 (0.055, 0.202, 0.162, 0.154, 0.004),
                 (0.066, 0.197, 0.157, 0.149, 0.004)], n, P["trim"])
        for i in range(8):
            a = TAU * (i + 0.5) / 8.0
            rivet(b, (math.cos(a) * 0.198, 0.330, 0.004 + math.sin(a) * 0.138), 0.006, P["accent"])

    else:  # obsidian
        # 胸口菱形嵌板 + 背板 + 领口/下摆亮边 + 侧棱
        facet(b, (0.0, 0.300, 0.162), 0.100, 0.140, 0.016, P["body"], P["trim"], math.radians(45))
        facet(b, (0.0, 0.286, -0.138), 0.092, 0.126, 0.016, P["body"], P["trim"], math.radians(45))
        hoop(b, [(0.466, 0.139, 0.101, 0.097, 0.004),
                 (0.472, 0.142, 0.104, 0.100, 0.004),
                 (0.478, 0.139, 0.101, 0.097, 0.004)], n, P["accent"])
        hoop(b, [(0.048, 0.197, 0.157, 0.149, 0.004),
                 (0.056, 0.200, 0.160, 0.152, 0.004),
                 (0.064, 0.197, 0.157, 0.149, 0.004)], n, P["accent"])
        for sx in (-1.0, 1.0):
            rod(b, (0.180 * sx, 0.420, 0.086), (0.180 * sx, 0.150, 0.096), 0.008, P["accent"])


# ================================================================ 肩（挂点 = 肩线中心）
def build_shoulders(b, tier, P):
    prof = [(-0.048, 0.028, 0.026), (-0.024, 0.074, 0.072), (0.008, 0.100, 0.096),
            (0.042, 0.108, 0.104), (0.074, 0.104, 0.100), (0.098, 0.092, 0.090)]
    for sx in (-1.0, 1.0):
        # 上臂轴（外张 9° / 前压 4°）：左右必须镜像 x 分量，否则左片会朝里扣
        d = (0.1557 * sx, -0.9796, 0.0843)
        o = (0.180 * sx, 0.0, 0.0)
        inner = math.pi if sx > 0 else 0.0        # 开口朝向身体内侧
        a0, a1 = inner + math.radians(38), inner + math.radians(322)
        tube(b, o, d, prof, 10, P["body"], P["trim"], thick=0.012, a0=a0, a1=a1)
        # 下沿收口 + 第二层甲叶（四档共有），让护肩读成叠片而不是一颗圆球
        tube_hoop(b, o, d, [(0.054, 0.106, 0.102), (0.064, 0.112, 0.108),
                            (0.074, 0.106, 0.102)], 10, P["trim"], a0=a0, a1=a1)
        tube(b, o, d, [(0.080, 0.098, 0.096), (0.098, 0.082, 0.080)], 10,
             P["trim"], P["trim"], thick=0.010, a0=a0, a1=a1)

        if tier == "straw":
            for tt, r in ((0.010, 0.096), (0.072, 0.104)):
                tube_hoop(b, o, d, [(tt - 0.009, r - 0.002, r - 0.004),
                                    (tt, r, r - 0.002),
                                    (tt + 0.009, r - 0.002, r - 0.004)], 10, _mul(P["body"], 1.32),
                          a0=a0, a1=a1)
            for i in range(3):
                a = a0 + (a1 - a0) * (i + 0.5) / 3.0
                box(b, (o[0] + 0.076 * math.cos(a), -0.104, 0.076 * math.sin(a)),
                    0.028, 0.034, 0.028, P["accent"])
        elif tier == "hide":
            tube(b, o, d, [(-0.050, 0.020, 0.020), (0.002, 0.098, 0.096)], 10,
                 P["trim"], P["trim"], thick=0.016, a0=a0, a1=a1)
            for i in range(4):
                a = a0 + (a1 - a0) * (i + 0.5) / 4.0
                box(b, (o[0] + 0.078 * math.cos(a), 0.026, 0.076 * math.sin(a)),
                    0.030, 0.034, 0.030, P["trim"])
            rod(b, (o[0] * 1.02, 0.008, 0.082), (o[0] * 0.93, -0.100, 0.074), 0.012, P["trim"])
            box(b, (o[0] * 0.98, -0.070, 0.076), 0.060, 0.048, 0.018, P["accent"])
        elif tier == "iron":
            tube_hoop(b, o, d, [(0.018, 0.100, 0.098), (0.028, 0.103, 0.100),
                                (0.038, 0.100, 0.098)], 10, P["trim"], a0=a0, a1=a1)
            rod(b, (o[0] - 0.050, 0.016, 0.066), (o[0] + 0.050, -0.052, 0.080), 0.012, P["trim"])
            for i in range(3):
                a = a0 + (a1 - a0) * (i + 0.5) / 3.0
                rivet(b, (o[0] + 0.096 * math.cos(a), -0.034, 0.094 * math.sin(a)),
                      0.007, P["accent"])
        else:
            facet(b, (o[0], 0.004, 0.094), 0.060, 0.044, 0.012, P["body"], P["trim"],
                  math.radians(20))
            rod(b, (o[0] - 0.074, -0.024, 0.056), (o[0] + 0.074, -0.024, 0.056), 0.009,
                P["trim"])
            box(b, (o[0] + 0.050 * (1.0 if sx > 0 else -1.0), -0.070, 0.034),
                0.024, 0.042, 0.024, P["trim"])


# ================================================================ 臂（挂点 = 肘线中心）
def build_arms(b, tier, P):
    # 两端都做卷口（半径先收再放），开孔缩到比前臂还细，扣在手臂上不露大洞。
    prof = [(0.000, 0.044, 0.042), (0.014, 0.066, 0.064), (0.034, 0.060, 0.058),
            (0.096, 0.056, 0.054), (0.166, 0.050, 0.048), (0.196, 0.058, 0.056),
            (0.216, 0.052, 0.050), (0.226, 0.040, 0.038)]
    for sx in (-1.0, 1.0):
        u = (0.1564 * sx, -0.9834, 0.1202)     # 前臂轴（肘 → 腕），左右镜像 x
        o = (0.220 * sx, 0.0, 0.0)
        tube(b, o, u, prof, 8, P["body"], P["trim"], thick=0.010)

        if tier == "straw":
            for tt, r in ((0.048, 0.059), (0.086, 0.058), (0.126, 0.055), (0.170, 0.051)):
                tube_hoop(b, o, u, [(tt - 0.008, r - 0.001, r - 0.003),
                                    (tt, r + 0.002, r),
                                    (tt + 0.008, r - 0.001, r - 0.003)], 8, _mul(P["body"], 1.32))
        elif tier == "hide":
            tube_hoop(b, o, u, [(0.160, 0.052, 0.050), (0.178, 0.058, 0.056),
                                (0.196, 0.054, 0.052)], 8, P["body"])
            for i in range(3):
                a = TAU * (i + 0.5) / 3.0
                box(b, (o[0] + 0.052 * math.cos(a), -0.186, 0.050 * math.sin(a)),
                    0.026, 0.034, 0.026, P["trim"])
            rod(b, (o[0], -0.046, 0.056), (o[0], -0.146, 0.068), 0.010, P["trim"])
        elif tier == "iron":
            tube_hoop(b, o, u, [(0.046, 0.058, 0.056), (0.056, 0.061, 0.059),
                                (0.066, 0.058, 0.056)], 8, P["trim"])
            rod(b, (o[0] - 0.010, -0.018, 0.050), (o[0] + 0.006, -0.186, 0.062), 0.010,
                P["trim"])
            for tt in (0.034, 0.120):
                for i in range(2):
                    a = TAU * (0.20 + 0.5 * i)
                    rivet(b, (o[0] + 0.058 * math.cos(a), -tt, 0.056 * math.sin(a)),
                          0.006, P["accent"])
        else:
            for tt in (0.056, 0.132):
                facet(b, (o[0], -tt, 0.050), 0.038, 0.034, 0.012, P["body"], P["trim"],
                      math.radians(45))
            rod(b, (o[0] - 0.006, -0.022, 0.054), (o[0] + 0.010, -0.190, 0.066), 0.007,
                P["trim"])
            box(b, (o[0] + 0.024 * (1.0 if sx > 0 else -1.0), -0.026, 0.026),
                0.018, 0.048, 0.018, P["trim"])


# ================================================================ 腰（挂点 = 骨盆中心）
def build_belt(b, tier, P):
    n = 12
    shell(b, [(0.060, 0.212, 0.172, 0.166, 0.0),
              (0.020, 0.216, 0.176, 0.170, 0.0),
              (-0.012, 0.212, 0.172, 0.166, 0.0)], n, P["body"], P["trim"], thick=0.012)
    # 下摆围裙（四档共有的腰封）
    shell(b, [(-0.010, 0.212, 0.172, 0.166, 0.0),
              (-0.076, 0.224, 0.180, 0.174, 0.0),
              (-0.140, 0.230, 0.186, 0.180, 0.0)], n, P["body"], P["trim"], thick=0.012)

    if tier == "straw":
        for y, rx, rz in ((0.044, 0.214, 0.174), (0.000, 0.218, 0.178)):
            hoop(b, [(y - 0.009, rx, rz, rz - 0.004, 0.0),
                     (y, rx + 0.002, rz + 0.002, rz - 0.002, 0.0),
                     (y + 0.009, rx, rz, rz - 0.004, 0.0)], n, _mul(P["body"], 1.32))
        box(b, (0.0, 0.028, 0.182), 0.070, 0.046, 0.028, _mul(P["body"], 1.32))
        box(b, (0.0, 0.014, 0.191), 0.034, 0.024, 0.014, P["accent"])
        for i in range(4):
            a = TAU * (i + 0.5) / 4.0
            if math.sin(a) > 0.5:
                continue            # 正面已有绳结
            box(b, (math.cos(a) * 0.216, -0.116, math.sin(a) * 0.176),
                0.028, 0.036, 0.028, P["accent"])
    elif tier == "hide":
        hoop(b, [(0.044, 0.214, 0.174, 0.168, 0.0),
                 (0.052, 0.218, 0.178, 0.172, 0.0),
                 (0.060, 0.214, 0.174, 0.168, 0.0)], n, P["trim"])
        for x in (-0.086, 0.0, 0.086):
            box(b, (x, -0.088, 0.174), 0.062, 0.104, 0.024, P["body"])
            rivet(b, (x, -0.132, 0.184), 0.007, P["accent"])
        box(b, (0.0, 0.026, 0.183), 0.086, 0.054, 0.028, P["accent"])
        box(b, (0.0, 0.026, 0.193), 0.048, 0.028, 0.010, P["trim"])
    elif tier == "iron":
        # 四段甲叶（贴合围裙的弧段）+ 铆钉 + 腰扣
        for i in range(4):
            a0 = TAU * i / 4.0 + 0.06
            a1 = TAU * (i + 1) / 4.0 - 0.06
            hoop(b, [(-0.012, 0.213, 0.173, 0.167, 0.0),
                     (-0.070, 0.224, 0.180, 0.174, 0.0),
                     (-0.128, 0.229, 0.185, 0.179, 0.0)], 4, P["body"], a0, a1)
            am = (a0 + a1) * 0.5
            rivet(b, (math.cos(am) * 0.208, -0.014, math.sin(am) * 0.170), 0.008, P["accent"])
        hoop(b, [(0.044, 0.214, 0.174, 0.168, 0.0),
                 (0.052, 0.218, 0.178, 0.172, 0.0),
                 (0.060, 0.214, 0.174, 0.168, 0.0)], n, P["trim"])
        box(b, (0.0, 0.020, 0.182), 0.062, 0.048, 0.026, P["accent"])
        box(b, (0.0, 0.020, 0.192), 0.028, 0.022, 0.010, P["trim"])
    else:
        facet(b, (0.0, 0.018, 0.188), 0.056, 0.056, 0.014, P["body"], P["trim"], math.radians(45))
        hoop(b, [(0.044, 0.214, 0.174, 0.168, 0.0),
                 (0.051, 0.219, 0.179, 0.173, 0.0),
                 (0.058, 0.214, 0.174, 0.168, 0.0)], n, P["accent"])
        hoop(b, [(-0.126, 0.226, 0.182, 0.176, 0.0),
                 (-0.133, 0.231, 0.187, 0.181, 0.0),
                 (-0.140, 0.226, 0.182, 0.176, 0.0)], n, P["accent"])
        for i in range(4):
            a = TAU * (0.25 + i * 0.5) / 2.0
            facet(b, (math.cos(a) * 0.216, -0.070, math.sin(a) * 0.172),
                  0.046, 0.052, 0.012, P["body"], P["trim"], math.radians(45))


# ================================================================ 腿（挂点 = 髋线中心）
def build_legs(b, tier, P):
    dn = (0.0, -1.0, 0.0)
    # 两条筒的内侧面留 7 mm 缝（x=±0.0946、外径 0.090），不会在胯下互相穿模；
    # 上下端都做卷口，开孔收到比大腿/小腿还细，扣在腿上不露大洞。
    thigh = [(0.000, 0.068, 0.066), (0.016, 0.090, 0.088), (0.046, 0.086, 0.084),
             (0.130, 0.080, 0.078), (0.222, 0.072, 0.070), (0.240, 0.062, 0.060)]
    shin = [(0.000, 0.058, 0.056), (0.016, 0.076, 0.074), (0.046, 0.072, 0.070),
            (0.150, 0.062, 0.060), (0.204, 0.056, 0.054), (0.216, 0.058, 0.056),
            (0.226, 0.046, 0.044)]
    for sx in (-1.0, 1.0):
        x = 0.0946 * sx
        o1 = (x, -0.016, -0.008)
        o2 = (x, -0.250, -0.008)
        tube(b, o1, dn, thigh, 8, P["body"], P["trim"], thick=0.012)
        tube(b, o2, dn, shin, 8, P["body"], P["trim"], thick=0.012)
        # 护膝：前半圈的弧形膝甲（四档共有），不再是悬空的一块方块
        tube(b, (x, -0.222, -0.008), dn,
             [(0.000, 0.078, 0.074), (0.024, 0.090, 0.086), (0.052, 0.078, 0.074)], 6,
             P["trim"], P["trim"], thick=0.010,
             a0=math.radians(26), a1=math.radians(154))

        if tier == "straw":
            for tt, r in ((0.060, 0.083), (0.150, 0.077), (0.212, 0.073)):
                tube_hoop(b, o1, dn, [(tt - 0.009, r - 0.002, r - 0.004),
                                      (tt, r, r - 0.002),
                                      (tt + 0.009, r - 0.002, r - 0.004)], 8, _mul(P["body"], 1.32))
            for tt, r in ((0.090, 0.068), (0.170, 0.058)):
                tube_hoop(b, o2, dn, [(tt - 0.009, r - 0.002, r - 0.004),
                                      (tt, r, r - 0.002),
                                      (tt + 0.009, r - 0.002, r - 0.004)], 8, _mul(P["body"], 1.32))
            box(b, (x, -0.452, 0.034), 0.056, 0.026, 0.018, P["trim"])
        elif tier == "hide":
            tube_hoop(b, o1, dn, [(0.000, 0.072, 0.070), (0.014, 0.092, 0.090),
                                  (0.030, 0.088, 0.086)], 8, P["trim"])
            for i in range(4):
                a = TAU * (i + 0.5) / 4.0
                box(b, (x + 0.082 * math.cos(a), -0.030, -0.008 + 0.080 * math.sin(a)),
                    0.026, 0.030, 0.026, P["trim"])
            rod(b, (x, -0.046, 0.076), (x, -0.208, 0.072), 0.010, P["trim"])
            box(b, (x, -0.238, 0.060), 0.056, 0.030, 0.020, P["accent"])
        elif tier == "iron":
            tube_hoop(b, o1, dn, [(0.100, 0.080, 0.078), (0.110, 0.083, 0.081),
                                  (0.120, 0.080, 0.078)], 8, P["trim"])
            tube_hoop(b, o2, dn, [(0.096, 0.062, 0.060), (0.106, 0.066, 0.064),
                                  (0.116, 0.062, 0.060)], 8, P["trim"])
            rod(b, (x, -0.028, 0.078), (x, -0.216, 0.070), 0.010, P["trim"])
            rod(b, (x, -0.270, 0.062), (x, -0.452, 0.048), 0.009, P["trim"])
            for tt in (0.036, 0.172):
                rivet(b, (x, -0.016 - tt, 0.080), 0.007, P["accent"])
        else:
            facet(b, (x, -0.248, 0.068), 0.052, 0.044, 0.014, P["body"], P["trim"],
                  math.radians(45))
            rod(b, (x, -0.032, 0.080), (x, -0.214, 0.070), 0.007, P["trim"])
            rod(b, (x, -0.272, 0.064), (x, -0.454, 0.050), 0.007, P["trim"])
            box(b, (x, -0.040, 0.074), 0.026, 0.050, 0.016, P["trim"])


BUILDERS = {
    "head": build_head,
    "body": build_body,
    "shoulders": build_shoulders,
    "arms": build_arms,
    "belt": build_belt,
    "legs": build_legs,
}


# ================================================================ 构建 / 导出
def stem_of(slot, tier):
    return "craft_armor_%s_%s" % (slot, tier)


def model_bounds(ob):
    """Blender 世界坐标 → 模型坐标（Y 高、+Z 前）：(x, y, z) = (bx, bz, -by)。"""
    mn = [1e9, 1e9, 1e9]
    mx = [-1e9, -1e9, -1e9]
    for v in ob.data.vertices:
        w = ob.matrix_world @ v.co
        p = (w[0], w[2], -w[1])
        for i in range(3):
            mn[i] = min(mn[i], p[i])
            mx[i] = max(mx[i], p[i])
    return mn, mx


def run_one(slot, tier):
    P = PALETTE[tier]
    CM.reset_scene()
    b = Q.QB()
    BUILDERS[slot](b, tier, P)
    stem = stem_of(slot, tier)
    ob = Q.build(stem, b)
    mn, mx = model_bounds(ob)
    size = [mx[i] - mn[i] for i in range(3)]
    tris = len(ob.data.polygons) * 2
    glb = os.path.join(OUTDIR, stem + ".glb")
    ok = Q.export_glb(glb, [ob])
    nbytes = os.path.getsize(glb) if os.path.exists(glb) else 0
    print("[build] %-26s quads=%4d tris=%4d verts=%5d size=(%.3f,%.3f,%.3f) "
          "y=[%.3f,%.3f] z=[%.3f,%.3f] anchor=(%.3f,%.3f,%.3f) ok=%s bytes=%d"
          % (stem, len(b.q), tris, len(ob.data.vertices), size[0], size[1], size[2],
             mn[1], mx[1], mn[2], mx[2],
             ANCHOR[slot][0], ANCHOR[slot][1], ANCHOR[slot][2], ok, nbytes))
    if DO_ICONS:
        CM.icon_render([ob], os.path.join(ICONDIR, stem + ".png"))
    if DO_PREVIEW:
        for o in list(bpy.data.objects):
            if o.name.startswith(("IconCam", "IconSun", "IconFill")):
                bpy.data.objects.remove(o, do_unlink=True)
        CM.preview_render([ob], os.path.join(PREVDIR, stem + ".png"))
    return {
        "slot": slot, "tier": tier, "stem": stem,
        "tris": tris, "quads": len(b.q), "verts": len(ob.data.vertices),
        "bbox": {"min": [round(v, 4) for v in mn], "max": [round(v, 4) for v in mx]},
        "size": [round(v, 4) for v in size],
        "anchor": list(ANCHOR[slot]),
    }


# ================================================================ GLB 重导入校验
def verify_one(stem):
    CM.reset_scene()
    path = os.path.join(OUTDIR, stem + ".glb")
    bpy.ops.import_scene.gltf(filepath=path)
    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if not objs:
        return {"stem": stem, "import_ok": False}
    tris = 0
    colors = []
    mats = set()
    mn = [1e9, 1e9, 1e9]
    mx = [-1e9, -1e9, -1e9]
    for o in objs:
        o.data.calc_loop_triangles()
        tris += len(o.data.loop_triangles)
        for a in o.data.color_attributes:
            colors.append(a.name)
        for m in o.data.materials:
            if m:
                mats.add(m.name)
        for v in o.data.vertices:
            w = o.matrix_world @ v.co
            p = (w[0], w[2], -w[1])
            for i in range(3):
                mn[i] = min(mn[i], p[i])
                mx[i] = max(mx[i], p[i])
    return {
        "stem": stem, "import_ok": True, "meshes": len(objs), "tris": tris,
        "vcol_layers": sorted(set(colors)), "materials": sorted(mats),
        "bbox": {"min": [round(v, 4) for v in mn], "max": [round(v, 4) for v in mx]},
        "has_uv": any(len(o.data.uv_layers) > 0 for o in objs),
    }


def do_verify(stems):
    rows = []
    for st in stems:
        r = verify_one(st)
        rows.append(r)
        flag = "OK " if (r.get("import_ok") and r.get("vcol_layers")) else "BAD"
        print("[verify] %s %-26s tris=%s bbox=%s vcol=%s uv=%s" %
              (flag, st, r.get("tris"), r.get("bbox"), r.get("vcol_layers"),
               r.get("has_uv")))
    out = os.path.normpath(os.path.join(ROOT, "equipment_validate_20261215.json"))
    with open(out, "w") as f:
        json.dump({"generated": "2026-12-15", "source": os.path.basename(__file__),
                   "assets": rows}, f, ensure_ascii=False, indent=1)
    print("[verify] report ->", out)


def main():
    slots = [s for s in SLOT_ORDER if (not ONLY or s in ONLY)]
    tiers = [t for t in TIERS if (not TIER_ONLY or t in TIER_ONLY)]
    stems = [stem_of(s, t) for s in slots for t in tiers]
    if DO_VERIFY:
        do_verify(stems)
        return
    rows = []
    for s in slots:
        for t in tiers:
            rows.append(run_one(s, t))
    out = os.path.normpath(os.path.join(ROOT, "equipment_build_20261215.json"))
    with open(out, "w") as f:
        json.dump({"generated": "2026-12-15", "assets": rows}, f, ensure_ascii=False, indent=1)
    print("[done] assets=%d out=%s icons=%s previews=%s"
          % (len(rows), OUTDIR, DO_ICONS, DO_PREVIEW))


if __name__ == "__main__":
    main()
