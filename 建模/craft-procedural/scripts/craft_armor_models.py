"""护甲部件生成器（2026-12-15）。

背景：装备系统里 9 件工具/武器早有 craft_*.glb，护甲此前只有角色身上的程序化
甲片（cartoon_survivor.gd 的 _build_*_armor）和 item_icon.gd 的矢量图标，
没有独立 3D 资产。本脚本补齐四档护甲：6 个身体部位 + 独立出的双脚（feet）槽，
共 7 部位 × 4 档 = 28 件。腿甲只做绑腿/膝甲，鞋履单独成对、运行时挂 FootL/FootR。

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

# 部位顺序 = tools.gd 的 ARMOR_SLOTS（头/身/肩/臂/腰/腿/脚）
SLOT_ORDER = ["head", "body", "shoulders", "arms", "belt", "legs", "feet"]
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
    # 双脚仍然按「髋线中心」建模（局部 y = 模型 y − 0.575），与 legs 同一套坐标表；
    # 引擎侧把整件按 x 拆给 FootL / FootR 两个节点，挂点就是脚踝。
    "feet": (0.000, 0.575, 0.000),
}


# ================================================================ 图元
def _nrm(p0, p1, p2):
    ux, uy, uz = p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]
    vx, vy, vz = p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2]
    return (uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx)


def _mul(c, k):
    return (min(1.0, c[0] * k), min(1.0, c[1] * k), min(1.0, c[2] * k))


# ---- 顶点色显示提亮（2026-12-15）------------------------------------------
# 导出的 COLOR_0 是「线性反照率 × 明度色阶」，色阶本身还带 0.56–1.16 的 AO 分档；
# 引擎把它当线性反照率直接进光照，暗色阶被压两档（实测铁档主色 0.055 线性
# 在实机屏上只有 18–30/255，黑曜石趋近纯黑）。这里按**亮度**做一次幂次提亮：
#   L' = L^0.68，各通道等比放大（保持色相/饱和度比例），再乘回原来的明度色阶。
# 只抬暗部，不压高光，色阶相对关系（顶 > 前 > 侧 > 背 > 底）不变；
# 不是全局乘常数，也不改调色板本身（色板和 cartoon_survivor.ARMOR_TIERS 一致）。
LIFT_GAMMA = 0.68
## 逐档指数：调色板本身就是「越贵越暗」，同一条幂次会让黑曜石仍贴黑、
## 又让草编过曝。按档位选指数，把各档主体明度抬到「引擎里读得出材质」的区间：
## 草编 0.70（只轻抬）、兽皮 0.64、铁 0.55、黑曜石 0.52（抬得最多）。
LIFT_GAMMA_BY_TIER = {"straw": 0.70, "hide": 0.64, "iron": 0.55, "obsidian": 0.52}

## 靴体单独提亮（2026-12-15 二轮）：靴子挂在绑腿下端、正好落在小腿投影里，
## 引擎原样下和绑腿糊成一截。只抬靴体主壳的线性亮度（通道等比 → 色相/饱和度
## 不变，tone() 色阶照旧相乘）：最终倍数 = K^γ，草 1.44×、兽 1.51×、铁 1.38×、
## 黑曜石 1.41×。膝上绑腿、膝甲、踝箍用色一律不动。
BOOT_LIFT_K = {"straw": 2.00, "hide": 2.20, "iron": 2.20, "obsidian": 2.30}


def _lift(c):
    """按线性亮度做 gamma 提亮，保持通道比例（色相不变）。"""
    l = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    if l <= 1e-6:
        return c
    k = l ** (LIFT_GAMMA - 1.0)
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
    b.quad(b.v(*p0), b.v(*p1), b.v(*p2), b.v(*p3),
           _mul(_lift(col), tone(n) if k is None else k))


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


# ---------------------------------------------------------------- 档位递进用的小图元
def stitch_ring(b, y, rx, rzf, rzb, cz, count, col, size=0.012):
    """缝线：沿一圈等分撒小方块（草编=粗结，皮=细缝线）。"""
    for i in range(count):
        a = TAU * (i + 0.5) / count
        s, c = math.sin(a), math.cos(a)
        rz = rzf if s >= 0.0 else rzb
        box(b, (c * rx, y, cz + s * rz), size * 0.9, size * 1.5, size * 0.9, col)


def bevel_ring(b, y, rx, rzf, rzb, cz, n, col, out=0.004, h=0.010):
    """抛光倒角环：4 圈截面（3 段），中间一圈最鼓，读「磨圆的边」。"""
    rz0, rz1 = rzf - 0.002, rzb - 0.002
    hoop(b, [(y - h, rx, rz0, rz1, cz),
             (y - h * 0.35, rx + out, rz0 + out, rz1 + out, cz),
             (y + h * 0.35, rx + out, rz0 + out, rz1 + out, cz),
             (y + h, rx, rz0, rz1, cz)], n, col)


def bevel_tube(b, o, u, t, rx, rz, n, col, out=0.003, h=0.007):
    """沿任意轴的倒角环（臂/腿甲用）。"""
    tube_hoop(b, o, u, [(t - h, rx, rz), (t - h * 0.3, rx + out, rz + out),
                        (t + h * 0.3, rx + out, rz + out), (t + h, rx, rz)], n, col)


def patch(b, rings, n, col, trim, a0, a1, thick=0.010):
    """单层贴片（皮革护耳/甲叶）：只有外壁 + 上下沿，省面。"""
    shell(b, rings, n, col, trim, thick=thick, a0=a0, a1=a1, inner=False)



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
        # 草编（最粗朴）：一道压出的宽编箍 + 3 撮后侧毛边，此外什么都不加
        hoop(b, [(0.326, 0.239, 0.181, 0.195, -0.002),
                 (0.336, 0.247, 0.189, 0.203, -0.002),
                 (0.346, 0.239, 0.181, 0.195, -0.002)], n, _mul(P["body"], 1.30))
        for a in (math.radians(140), math.radians(180), math.radians(220)):
            box(b, (math.cos(a) * 0.236, 0.292, math.sin(a) * 0.190),
                0.030, 0.044, 0.030, P["accent"])

    elif tier == "hide":
        # 兽皮：两侧叠片护耳（单层贴片）+ 眉上一圈细缝线
        for a0, a1 in ((math.radians(-32), math.radians(32)),
                       (math.radians(148), math.radians(212))):
            patch(b, [(0.118, 0.244, 0.186, 0.200, 0.0),
                      (0.178, 0.246, 0.188, 0.202, 0.0),
                      (0.238, 0.243, 0.185, 0.199, 0.0)], 6,
                  P["body"], P["trim"], a0, a1)
        stitch_ring(b, 0.276, 0.248, 0.188, 0.202, 0.0, 8, P["accent"], 0.011)

    elif tier == "iron":
        # 铁：两道锻打箍（倒角）+ 护颊板带压边 + 顶脊 + 两条加强筋 + 8 颗铆钉
        bevel_ring(b, 0.300, 0.250, 0.190, 0.205, 0.0, 12, P["trim"], out=0.003, h=0.009)
        bevel_ring(b, 0.382, 0.212, 0.158, 0.170, -0.003, 12, P["trim"], out=0.004, h=0.008)
        for sx in (-1.0, 1.0):
            box(b, (0.236 * sx, 0.192, 0.046), 0.020, 0.130, 0.112, P["body"])
            box(b, (0.248 * sx, 0.192, 0.046), 0.010, 0.072, 0.056, P["trim"])
            rod(b, (0.132 * sx, 0.344, 0.128), (0.166 * sx, 0.404, 0.096), 0.008, P["trim"])
        rod(b, (0.0, 0.462, -0.086), (0.0, 0.470, 0.058), 0.013, P["trim"])
        for i in range(8):
            a = TAU * (i + 0.5) / 8.0
            rivet(b, (math.cos(a) * 0.248, 0.288, math.sin(a) * 0.192), 0.007, P["accent"])

    else:  # obsidian
        # 黑曜石（最精致）：3 层叠甲 + 2 道抛光倒角 + 4 块前棱面 + 6 条紫玻璃嵌线 + 4 角包片
        for y, rx, rz0, rz1 in ((0.302, 0.245, 0.186, 0.201),
                                (0.348, 0.233, 0.175, 0.189),
                                (0.398, 0.196, 0.147, 0.158)):
            hoop(b, [(y - 0.008, rx, rz0, rz1, -0.002),
                     (y, rx + 0.005, rz0 + 0.005, rz1 + 0.005, -0.002),
                     (y + 0.008, rx, rz0, rz1, -0.002)], 12, P["body"])
        bevel_ring(b, 0.268, 0.246, 0.186, 0.202, 0.0, 12, P["accent"], out=0.004, h=0.008)
        bevel_ring(b, 0.430, 0.138, 0.105, 0.114, -0.004, 12, P["accent"], out=0.004, h=0.007)
        for cx, cy, hh in ((0.072, 0.300, 0.052), (-0.072, 0.300, 0.052),
                           (0.058, 0.366, 0.044), (-0.058, 0.366, 0.044)):
            facet(b, (cx, cy, 0.176 if cy < 0.33 else 0.164), 0.044, hh, 0.012,
                  P["body"], P["trim"], math.radians(45))
        for i in range(6):
            a = TAU * i / 6.0
            rod(b, (math.cos(a) * 0.226, 0.288, math.sin(a) * 0.190),
                (math.cos(a) * 0.148, 0.412, math.sin(a) * 0.122), 0.005, P["accent"])
        for a in (0.0, math.pi, math.radians(90), math.radians(270)):
            box(b, (math.cos(a) * 0.230, 0.262, math.sin(a) * 0.182), 0.020, 0.030, 0.020,
                P["trim"])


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
        # 草编（最粗朴）：一道横编箍 + 一个前腰结，只有两件零件
        hoop(b, [(0.150, 0.200, 0.160, 0.144, 0.003),
                 (0.160, 0.205, 0.165, 0.149, 0.003),
                 (0.170, 0.200, 0.160, 0.144, 0.003)], n, _mul(P["body"], 1.30))
        box(b, (0.0, 0.156, 0.160), 0.052, 0.032, 0.020, P["accent"])

    elif tier == "hide":
        # 兽皮：毛领叠片 + 一圈缝线 + 前后下摆皮片 + 骨扣
        patch(b, [(0.442, 0.192, 0.146, 0.132, 0.005),
                  (0.492, 0.150, 0.108, 0.104, 0.007)], 8,
              P["body"], P["trim"], math.radians(-70), math.radians(250))
        stitch_ring(b, 0.310, 0.192, 0.140, 0.126, 0.004, 6, P["accent"], 0.010)
        box(b, (0.0, 0.086, 0.158), 0.230, 0.062, 0.018, P["body"])
        box(b, (0.0, 0.074, -0.138), 0.238, 0.046, 0.018, P["body"])
        box(b, (0.0, 0.150, 0.162), 0.038, 0.030, 0.016, P["accent"])

    elif tier == "iron":
        # 铁：三条竖锻缝 + 护喉圈 + 前中龙骨 + 2 道倒角箍 + 铆钉
        for i in range(3):
            box(b, (-0.070 + 0.070 * i, 0.250, 0.150), 0.018, 0.300, 0.014, P["trim"])
        shell(b, [(0.452, 0.146, 0.108, 0.104, 0.004),
                  (0.500, 0.122, 0.088, 0.086, 0.008)], 8, P["trim"], P["trim"], thick=0.010)
        rod(b, (0.0, 0.404, 0.146), (0.0, 0.096, 0.150), 0.011, P["trim"])
        bevel_ring(b, 0.140, 0.198, 0.158, 0.142, 0.003, 10, P["trim"], out=0.004, h=0.009)
        bevel_ring(b, 0.360, 0.191, 0.138, 0.126, 0.004, 10, P["trim"], out=0.004, h=0.009)
        for i in range(4):
            a = TAU * (i + 0.5) / 4.0
            rivet(b, (math.cos(a) * 0.200, 0.250, 0.004 + math.sin(a) * 0.140), 0.007, P["accent"])

    else:  # obsidian
        # 黑曜石（最精致）：前后菱形嵌板 + 3 层叠甲 + 2 道抛光倒角 + 4 条侧嵌线 + 6 铆点
        facet(b, (0.0, 0.300, 0.162), 0.086, 0.120, 0.014, P["body"], P["trim"], math.radians(45))
        facet(b, (0.0, 0.286, -0.140), 0.080, 0.108, 0.014, P["body"], P["trim"], math.radians(45))
        for y, rx, rz0, rz1 in ((0.126, 0.202, 0.161, 0.145),
                                (0.196, 0.194, 0.146, 0.136),
                                (0.256, 0.184, 0.126, 0.120)):
            hoop(b, [(y - 0.007, rx, rz0, rz1, 0.002),
                     (y, rx + 0.005, rz0 + 0.005, rz1 + 0.005, 0.002),
                     (y + 0.007, rx, rz0, rz1, 0.002)], 12, P["body"])
        bevel_ring(b, 0.470, 0.140, 0.102, 0.098, 0.004, 12, P["accent"], out=0.004, h=0.008)
        bevel_ring(b, 0.060, 0.190, 0.150, 0.144, 0.004, 12, P["accent"], out=0.004, h=0.008)
        for sx in (-1.0, 1.0):
            rod(b, (0.176 * sx, 0.420, 0.088), (0.176 * sx, 0.150, 0.098), 0.006, P["accent"])
            rod(b, (0.176 * sx, 0.420, -0.070), (0.176 * sx, 0.150, -0.060), 0.006, P["accent"])
        for i in range(6):
            a = TAU * (i + 0.5) / 6.0
            rivet(b, (math.cos(a) * 0.196, 0.340, 0.004 + math.sin(a) * 0.134), 0.006, P["accent"])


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
            # 草编（最粗朴）：一道粗编箍，压在最鼓的一圈上
            tube_hoop(b, o, d, [(0.028, 0.104, 0.100), (0.040, 0.109, 0.105),
                                (0.052, 0.104, 0.100)], 10, _mul(P["body"], 1.30),
                      a0=a0, a1=a1)
        elif tier == "hide":
            # 兽皮：叠一层皮革贴片 + 缝线 + 皮条 + 骨扣
            tube(b, o, d, [(0.006, 0.104, 0.100), (0.030, 0.110, 0.106)], 8,
                 P["body"], P["trim"], thick=0.014, inner=False, a0=a0, a1=a1)
            for i in range(3):
                a = a0 + (a1 - a0) * (i + 0.5) / 3.0
                box(b, (o[0] + 0.078 * math.cos(a), -0.030, 0.078 * math.sin(a)),
                    0.024, 0.026, 0.024, P["accent"])
            rod(b, (o[0] * 1.02, 0.010, 0.082), (o[0] * 0.94, -0.086, 0.076), 0.010, P["trim"])
            box(b, (o[0] * 0.98, -0.062, 0.078), 0.044, 0.032, 0.016, P["trim"])
        elif tier == "iron":
            # 铁：上下两道锻打倒角 + 顺着臂轴的加强筋 + 铆钉
            bevel_tube(b, o, d, 0.020, 0.101, 0.098, 10, P["trim"], out=0.005, h=0.008)
            bevel_tube(b, o, d, 0.084, 0.098, 0.096, 10, P["trim"], out=0.005, h=0.008)
            rod(b, (o[0] - 0.048, 0.020, 0.070), (o[0] + 0.048, -0.048, 0.078), 0.010, P["trim"])
            for i in range(4):
                a = a0 + (a1 - a0) * (i + 0.5) / 4.0
                rivet(b, (o[0] + 0.098 * math.cos(a), -0.026, 0.096 * math.sin(a)),
                      0.007, P["accent"])
        else:
            # 黑曜石（最精致）：3 层叠片 + 2 道抛光倒角 + 2 条紫玻璃嵌线 + 角包片
            for tt, r in ((0.016, 0.100), (0.048, 0.098), (0.080, 0.090)):
                tube_hoop(b, o, d, [(tt - 0.006, r, r - 0.004), (tt, r + 0.005, r + 0.001),
                                    (tt + 0.006, r, r - 0.004)], 10, P["body"],
                          a0=a0, a1=a1)
            bevel_tube(b, o, d, 0.032, 0.096, 0.093, 10, P["accent"], out=0.004, h=0.007)
            bevel_tube(b, o, d, 0.066, 0.094, 0.091, 10, P["accent"], out=0.004, h=0.007)
            for s2 in (-1.0, 1.0):
                a = (a0 + a1) * 0.5
                rod(b, (o[0] + 0.086 * math.cos(a) - 0.020 * s2, 0.010, 0.084 * math.sin(a)),
                    (o[0] + 0.086 * math.cos(a) - 0.020 * s2, -0.070, 0.082 * math.sin(a)),
                    0.005, P["accent"])
            for a in (a0 + 0.30, a1 - 0.30):
                box(b, (o[0] + 0.094 * math.cos(a), -0.040, 0.092 * math.sin(a)),
                    0.020, 0.036, 0.020, P["trim"])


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
            # 草编（最粗朴）：一道麻绳箍 + 一道草编箍，别的不加
            tube_hoop(b, o, u, [(0.058, 0.057, 0.055), (0.068, 0.061, 0.059),
                                (0.078, 0.057, 0.055)], 8, _mul(P["body"], 1.30))
        elif tier == "hide":
            # 兽皮：腕口叠一层皮革 + 缝线 + 皮条 + 骨扣
            tube(b, o, u, [(0.150, 0.050, 0.048), (0.182, 0.054, 0.052)], 8,
                 P["body"], P["trim"], thick=0.010, inner=False)
            for i in range(3):
                a = TAU * (i + 0.5) / 3.0
                box(b, (o[0] + 0.048 * math.cos(a), -0.170, 0.046 * math.sin(a)),
                    0.022, 0.024, 0.022, P["accent"])
            box(b, (o[0] + 0.050 * (1.0 if sx > 0 else -1.0), -0.100, 0.030),
                0.016, 0.036, 0.016, P["trim"])
            rod(b, (o[0], -0.076, 0.050), (o[0], -0.150, 0.048), 0.008, P["trim"])
        elif tier == "iron":
            # 铁：肘口/腕口两道锻打倒角 + 前臂龙骨 + 3 颗铆钉
            bevel_tube(b, o, u, 0.030, 0.060, 0.058, 8, P["trim"], out=0.004, h=0.007)
            bevel_tube(b, o, u, 0.204, 0.053, 0.051, 8, P["trim"], out=0.004, h=0.007)
            rod(b, (o[0] - 0.008, -0.016, 0.048), (o[0] + 0.008, -0.196, 0.058), 0.009,
                P["trim"])
            for tt in (0.070, 0.124, 0.178):
                rivet(b, (o[0], -tt, 0.050), 0.006, P["accent"])
        else:
            # 黑曜石（最精致）：3 层叠片 + 2 道抛光倒角 + 2 条紫嵌线 + 端头包片
            for tt, r in ((0.036, 0.058), (0.112, 0.054), (0.188, 0.050)):
                tube_hoop(b, o, u, [(tt - 0.006, r - 0.002, r - 0.004),
                                    (tt, r + 0.004, r + 0.002),
                                    (tt + 0.006, r - 0.002, r - 0.004)], 8, P["body"])
            bevel_tube(b, o, u, 0.074, 0.056, 0.054, 8, P["accent"], out=0.003, h=0.006)
            bevel_tube(b, o, u, 0.150, 0.052, 0.050, 8, P["accent"], out=0.003, h=0.006)
            for s2 in (-1.0, 1.0):
                rod(b, (o[0] + 0.030 * s2, -0.030, 0.046), (o[0] + 0.028 * s2, -0.200, 0.050),
                    0.004, P["accent"])
            box(b, (o[0], -0.014, 0.040), 0.030, 0.014, 0.026, P["trim"])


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
        # 草编（最粗朴）：一道粗编腰带 + 前腰绳结
        hoop(b, [(0.032, 0.213, 0.173, 0.167, 0.0),
                 (0.044, 0.219, 0.179, 0.173, 0.0),
                 (0.056, 0.213, 0.173, 0.167, 0.0)], n, _mul(P["body"], 1.30))
        box(b, (0.0, 0.026, 0.176), 0.056, 0.040, 0.024, P["accent"])
        box(b, (0.0, 0.046, 0.150), 0.030, 0.026, 0.014, P["trim"])
    elif tier == "hide":
        # 兽皮：腰带箍 + 3 片叠皮 + 骨扣 + 4 处缝线
        hoop(b, [(0.040, 0.213, 0.173, 0.167, 0.0),
                 (0.050, 0.218, 0.178, 0.172, 0.0),
                 (0.060, 0.213, 0.173, 0.167, 0.0)], n, P["trim"])
        for x in (-0.090, 0.0, 0.090):
            box(b, (x, -0.086, 0.174), 0.058, 0.096, 0.020, P["body"])
            rivet(b, (x, -0.126, 0.180), 0.006, P["accent"])
        box(b, (0.0, 0.024, 0.180), 0.076, 0.048, 0.024, P["accent"])
        box(b, (0.0, 0.024, 0.190), 0.040, 0.024, 0.010, P["trim"])
        stitch_ring(b, -0.104, 0.228, 0.184, 0.178, 0.0, 4, P["accent"], 0.010)
    elif tier == "iron":
        # 铁：四段甲叶 + 2 道锻打倒角 + 腰扣 + 铆钉 + 2 条竖筋
        for i in range(4):
            a0 = TAU * i / 4.0 + 0.06
            a1 = TAU * (i + 1) / 4.0 - 0.06
            hoop(b, [(-0.012, 0.213, 0.173, 0.167, 0.0),
                     (-0.070, 0.224, 0.180, 0.174, 0.0),
                     (-0.128, 0.229, 0.185, 0.179, 0.0)], 4, P["body"], a0, a1)
            am = (a0 + a1) * 0.5
            rivet(b, (math.cos(am) * 0.206, -0.014, math.sin(am) * 0.168), 0.008, P["accent"])
        bevel_ring(b, 0.040, 0.214, 0.174, 0.168, 0.0, 12, P["trim"], out=0.004, h=0.009)
        bevel_ring(b, -0.120, 0.226, 0.182, 0.176, 0.0, 12, P["trim"], out=0.004, h=0.009)
        box(b, (0.0, 0.020, 0.180), 0.060, 0.044, 0.024, P["accent"])
        box(b, (0.0, 0.020, 0.190), 0.026, 0.020, 0.010, P["trim"])
        for sx in (-1.0, 1.0):
            rod(b, (0.120 * sx, 0.036, 0.150), (0.150 * sx, -0.116, 0.150), 0.007, P["trim"])
    else:
        # 黑曜石（最精致）：4 段叠层甲叶 + 3 道抛光倒角 + 4 块棱面 + 4 铆点 + 2 条紫嵌线
        for i in range(4):
            a0 = TAU * i / 4.0 + 0.10
            a1 = TAU * (i + 1) / 4.0 - 0.10
            hoop(b, [(-0.010, 0.212, 0.172, 0.166, 0.0),
                     (-0.056, 0.221, 0.178, 0.172, 0.0),
                     (-0.072, 0.224, 0.181, 0.175, 0.0),
                     (-0.130, 0.229, 0.185, 0.179, 0.0)], 6, P["body"], a0, a1)
            am = (a0 + a1) * 0.5
            rivet(b, (math.cos(am) * 0.214, -0.062, math.sin(am) * 0.174), 0.006, P["accent"])
        bevel_ring(b, 0.044, 0.214, 0.174, 0.168, 0.0, 12, P["accent"], out=0.004, h=0.007)
        bevel_ring(b, -0.018, 0.214, 0.174, 0.168, 0.0, 12, P["accent"], out=0.004, h=0.006)
        bevel_ring(b, -0.128, 0.226, 0.182, 0.176, 0.0, 12, P["accent"], out=0.004, h=0.007)
        facet(b, (0.0, 0.016, 0.184), 0.048, 0.048, 0.012, P["body"], P["trim"], math.radians(45))
        for sx in (-1.0, 1.0):
            rod(b, (0.126 * sx, 0.038, 0.152), (0.156 * sx, -0.120, 0.152), 0.005, P["accent"])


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
            # 草编（最粗朴）：只在大腿一道麻绳箍 + 脚踝一道草绳
            tube_hoop(b, o1, dn, [(0.112, 0.079, 0.077), (0.122, 0.083, 0.081),
                                  (0.132, 0.079, 0.077)], 8, _mul(P["body"], 1.30))
            box(b, (x, -0.300, 0.056), 0.048, 0.024, 0.014, P["trim"])
        elif tier == "hide":
            # 兽皮：膝下叠片 + 缝线 + 皮条 + 骨扣 + 脚踝压条 + 踝部缝线
            tube(b, o2, dn, [(0.030, 0.072, 0.070), (0.062, 0.068, 0.066)], 8,
                 P["body"], P["trim"], thick=0.010, inner=False)
            for i in range(3):
                a = TAU * (i + 0.5) / 3.0
                box(b, (x + 0.066 * math.cos(a), -0.336, -0.008 + 0.064 * math.sin(a)),
                    0.022, 0.024, 0.022, P["accent"])
            for i in range(4):
                a = TAU * (i + 0.5) / 4.0
                box(b, (x + 0.062 * math.cos(a), -0.446, -0.008 + 0.060 * math.sin(a)),
                    0.018, 0.018, 0.018, P["accent"])
            rod(b, (x, -0.046, 0.076), (x, -0.204, 0.070), 0.009, P["trim"])
            box(b, (x, -0.232, 0.058), 0.048, 0.026, 0.018, P["accent"])
            box(b, (x, -0.438, 0.040), 0.052, 0.020, 0.014, P["trim"])
        elif tier == "iron":
            # 铁：大腿/小腿各一道锻打倒角 + 前后龙骨 + 铆钉 + 膝口压边
            bevel_tube(b, o1, dn, 0.100, 0.082, 0.080, 8, P["trim"], out=0.004, h=0.008)
            bevel_tube(b, o2, dn, 0.120, 0.064, 0.062, 8, P["trim"], out=0.004, h=0.008)
            rod(b, (x, -0.028, 0.076), (x, -0.212, 0.068), 0.009, P["trim"])
            rod(b, (x, -0.272, 0.060), (x, -0.450, 0.046), 0.008, P["trim"])
            for tt in (0.048, 0.166):
                rivet(b, (x, -0.016 - tt, 0.078), 0.006, P["accent"])
            for tt in (0.036, 0.190):
                rivet(b, (x, -0.250 - tt, 0.066), 0.006, P["accent"])
            tube_hoop(b, o2, dn, [(0.000, 0.072, 0.070), (0.008, 0.077, 0.075),
                                  (0.016, 0.072, 0.070)], 8, P["trim"])
        else:
            # 黑曜石（最精致）：3 层叠片 + 2 道抛光倒角 + 膝前棱面 + 紫嵌线 + 脚踝包片
            for tt, r in ((0.046, 0.082), (0.128, 0.076), (0.204, 0.070)):
                tube_hoop(b, o1, dn, [(tt - 0.006, r - 0.002, r - 0.004),
                                      (tt, r + 0.004, r + 0.002),
                                      (tt + 0.006, r - 0.002, r - 0.004)], 8, P["body"])
            for tt, r in ((0.070, 0.068), (0.146, 0.060)):
                tube_hoop(b, o2, dn, [(tt - 0.006, r - 0.002, r - 0.004),
                                      (tt, r + 0.004, r + 0.002),
                                      (tt + 0.006, r - 0.002, r - 0.004)], 8, P["body"])
            bevel_tube(b, o1, dn, 0.088, 0.083, 0.081, 8, P["accent"], out=0.003, h=0.006)
            bevel_tube(b, o2, dn, 0.108, 0.064, 0.062, 8, P["accent"], out=0.003, h=0.006)
            facet(b, (x, -0.250, 0.070), 0.040, 0.038, 0.010, P["body"], P["trim"],
                  math.radians(45))
            rod(b, (x + 0.030 * sx, -0.030, 0.072), (x + 0.028 * sx, -0.450, 0.042),
                0.004, P["accent"])
            box(b, (x, -0.456, 0.038), 0.044, 0.018, 0.014, P["trim"])


# ================================================================ 脚（挂点 = 髋线中心）
def build_feet(b, tier, P):
    """成对鞋履（2026-12-15 四轮重做鞋型）。

    坐标口径与 legs 一致：局部原点仍是髋线中心（0, 0.575, 0），引擎按 x 拆左右、
    挂 FootL/FootR，只做平移。包络 x ±0.163、y −0.575…−0.444、z −0.073…0.171。
    """
    for sx in (-1.0, 1.0):
        shoe(b, tier, P, 0.0946 * sx, sx)


def _shoe_loft(b, x, rings, col, trim, n=10, caps=True):
    """鞋体放样（2026-12-15 重做鞋型）：rings=[(z, rx, yb, yt)]，截面在 XY、沿 +Z。

    截面用「下扁上圆」的超椭圆：脚底半段指数 0.55（平、能压住地面），
    脚背半段 0.82（圆、鞋头收得回来）。第一/最后一环半径小，前后自然收圆，
    不再用方块鞋头 + 平板鞋底。qb 只吃四边形，前后用小端面方块封口。
    """
    rows = []
    for (z, rx, yb, yt) in rings:
        yc = (yb + yt) * 0.5
        ry = (yt - yb) * 0.5
        row = []
        for j in range(n):
            a = TAU * j / n
            ca, sa = math.cos(a), math.sin(a)
            p = 0.55 if sa < 0.0 else 0.82
            px = rx * math.copysign(abs(ca) ** p, ca)
            py = yc + ry * math.copysign(abs(sa) ** p, sa)
            row.append((x + px, py, z))
        rows.append(row)
    for i in range(len(rows) - 1):
        for j in range(n):
            j2 = (j + 1) % n
            q(b, [rows[i][j], rows[i][j2], rows[i + 1][j2], rows[i + 1][j]], col)
    if caps:
        for idx in (0, len(rings) - 1):
            r = rings[idx]
            box(b, (x, (r[2] + r[3]) * 0.5, r[0]),
                r[1] * 2.04, (r[3] - r[2]) * 0.98, 0.008, trim)


# 鞋口筒截面（t 沿 −Y 从鞋口顶量下去，rx/rz 为 X/Z 半宽）：鞋体与铆钉落点共用
SHOE_CUFF_PROF = [(0.000, 0.058, 0.054), (0.013, 0.062, 0.058),
                  (0.040, 0.061, 0.057), (0.058, 0.064, 0.060),
                  (0.070, 0.057, 0.053)]
SHOE_CUFF_Y = -0.444          # 鞋口顶（沿 −Y 向下 0.070 m）
SHOE_CUFF_Z = -0.004          # 筒轴心的 z
RIVET_INSET = 0.0024          # 铆钉落点沿法线压进壳面的深度（0.6r，留内嵌量）


def _shoe_cuff(b, x, col, dark):
    """鞋口：上宽下窄的喇叭口，顶沿 −0.444 压住绑腿下缘（−0.476）32 mm。"""
    tube(b, (x, SHOE_CUFF_Y, SHOE_CUFF_Z), (0.0, -1.0, 0.0),
         SHOE_CUFF_PROF, 10, col, dark, thick=0.008)


def _shoe_ring_at(rings, z):
    """按 z 在 loft 环表上线性插值出截面 (rx, yb, yt)；z 超出环表返回 None。"""
    if z < rings[0][0] or z > rings[-1][0]:
        return None
    for i in range(len(rings) - 1):
        z0, z1 = rings[i][0], rings[i + 1][0]
        if z0 <= z <= z1:
            f = (z - z0) / (z1 - z0) if z1 > z0 else 0.0
            a, b = rings[i], rings[i + 1]
            return (a[1] + (b[1] - a[1]) * f,
                    a[2] + (b[2] - a[2]) * f,
                    a[3] + (b[3] - a[3]) * f)
    return None


def _shoe_loft_seat(rings, z, dx, y, inset=RIVET_INSET, n=64):
    """铆钉在鞋壳 loft 上的落点：取 z 处截面上离 (dx, y) 最近的轮廓点，
    再沿外向法线压入 inset（=0.6r，留内嵌量）。返回 (dx, y)，z 不在环内返回 None。

    截面与 _shoe_loft 同一套「下扁上圆」超椭圆：下半指数 0.55、上半 0.82。
    """
    ring = _shoe_ring_at(rings, z)
    if ring is None:
        return None
    rx, yb, yt = ring
    yc, ry = (yb + yt) * 0.5, (yt - yb) * 0.5
    pts = []
    for j in range(n + 1):
        a = -0.5 * math.pi + math.pi * j / n       # 下半 → 上半，只取 x ≥ 0 一侧
        ca, sa = math.cos(a), math.sin(a)
        p = 0.55 if sa < 0.0 else 0.82
        pts.append((rx * math.copysign(abs(ca) ** p, ca),
                    yc + ry * math.copysign(abs(sa) ** p, sa)))
    i = min(range(len(pts)),
            key=lambda k: (pts[k][0] - dx) ** 2 + (pts[k][1] - y) ** 2)
    p0, p1 = pts[max(i - 1, 0)], pts[min(i + 1, len(pts) - 1)]
    tl = math.hypot(p1[0] - p0[0], p1[1] - p0[1]) or 1.0
    nx, ny = (p1[1] - p0[1]) / tl, -(p1[0] - p0[0]) / tl
    if nx < 0.0:                                    # 法线统一朝外（+x 一侧）
        nx, ny = -nx, -ny
    return (pts[i][0] - nx * inset, pts[i][1] - ny * inset)


def _shoe_cuff_half_width(z, y):
    """鞋口筒在 (z, y) 处的 X 半宽；不在筒高或截面内返回 None。"""
    t = SHOE_CUFF_Y - y
    if t < 0.0 or t > SHOE_CUFF_PROF[-1][0]:
        return None
    rx, rz = SHOE_CUFF_PROF[-1][1], SHOE_CUFF_PROF[-1][2]
    for i in range(len(SHOE_CUFF_PROF) - 1):
        t0, t1 = SHOE_CUFF_PROF[i][0], SHOE_CUFF_PROF[i + 1][0]
        if t0 <= t <= t1:
            f = (t - t0) / (t1 - t0) if t1 > t0 else 0.0
            rx = SHOE_CUFF_PROF[i][1] + (SHOE_CUFF_PROF[i + 1][1] - SHOE_CUFF_PROF[i][1]) * f
            rz = SHOE_CUFF_PROF[i][2] + (SHOE_CUFF_PROF[i + 1][2] - SHOE_CUFF_PROF[i][2]) * f
            break
    dz = z - SHOE_CUFF_Z
    if abs(dz) >= rz:
        return None
    return rx * math.sqrt(1.0 - (dz / rz) ** 2)


def _shoe_sole(b, x, col, trim):
    """鞋底：前后掌落地、中段抬 8 mm 的足弓；厚度 13 mm，外沿比鞋身宽 3 mm。"""
    rings = [
        (-0.069, 0.020, -0.575, -0.561),
        (-0.062, 0.042, -0.575, -0.561),
        (-0.045, 0.056, -0.575, -0.562),
        (-0.020, 0.059, -0.575, -0.562),
        (0.004, 0.059, -0.568, -0.560),
        (0.040, 0.058, -0.569, -0.560),
        (0.080, 0.062, -0.575, -0.562),
        (0.120, 0.063, -0.575, -0.563),
        (0.148, 0.057, -0.575, -0.564),
        (0.160, 0.038, -0.574, -0.564),
        (0.165, 0.016, -0.572, -0.565),
    ]
    _shoe_loft(b, x, rings, col, trim, n=8)


def shoe(b, tier, P, x, sx):
    """单只鞋（2026-12-15 三轮重做鞋型）。

    轮廓：跟—足弓—前掌—圆鞋头，整只脚包住；鞋口从 −0.444 起压住绑腿下缘。
    包络：x ±0.163、y −0.575…−0.444、z −0.073…0.171；素体脚在穿鞋时整组隐藏。
    四档递进：草编（编底 + 草绳）→ 软皮（鞋筒 + 缝线）→ 铁（包边 + 铆钉）→
    黑曜石（叠层甲片 + 棱面 + 紫嵌线）。
    """
    bb = _mul(P["body"], BOOT_LIFT_K.get(tier, 1.18))   # 鞋身单独提亮，绑腿不变
    bd = _lift(_mul(P["body"], 0.86))
    rope = _lift(P["rope"])

    # 共有的鞋身轮廓：跟窄、踝高、前掌宽、鞋头在最后两环收圆
    body = [
        (-0.069, 0.016, -0.556, -0.536),
        (-0.066, 0.034, -0.562, -0.520),
        (-0.056, 0.050, -0.562, -0.505),
        (-0.030, 0.058, -0.562, -0.500),
        (0.000, 0.058, -0.562, -0.500),
        (0.022, 0.055, -0.562, -0.502),
        (0.058, 0.057, -0.562, -0.508),
        (0.098, 0.060, -0.562, -0.512),
        (0.132, 0.059, -0.562, -0.518),
        (0.154, 0.053, -0.562, -0.522),
        (0.166, 0.041, -0.561, -0.528),
        (0.167, 0.012, -0.548, -0.536),
    ]
    _shoe_loft(b, x, body, bb, bd)
    if tier == "straw":
        _shoe_sole(b, x, _mul(P["body"], 0.98), _mul(P["body"], 0.74))
    else:
        _shoe_sole(b, x, _mul(P["body"], 0.96), _mul(P["body"], 0.72))
    _shoe_cuff(b, x, bb, bd)

    if tier == "straw":
        # 草鞋：编底（侧面 4 道草束痕）+ 两道草绳绑带 + 脚背结 + 鞋头压条。
        for side in (-1.0, 1.0):
            for tz in (-0.026, 0.010, 0.048, 0.086):
                box(b, (x + side * 0.061, -0.568, tz), 0.007, 0.012, 0.020,
                    _lift(_mul(P["body"], 0.68)))
        for tz, ty in ((0.030, -0.496), (0.086, -0.508)):
            rod(b, (x - 0.052, ty, tz), (x + 0.052, ty - 0.004, tz + 0.004), 0.005, rope)
        box(b, (x, -0.504, 0.056), 0.022, 0.016, 0.020, rope)
        tube_hoop(b, (x, -0.470, -0.004), (0.0, -1.0, 0.0),
                  [(0.000, 0.062, 0.057), (0.008, 0.065, 0.060), (0.016, 0.061, 0.056)],
                  10, rope)
        rod(b, (x - 0.045, -0.522, 0.150), (x + 0.045, -0.522, 0.150), 0.004, rope)
        return

    if tier == "hide":
        # 软皮靴：两侧鞋筒缝线 + 鞋头/后跟压线 + 三排缝点 + 两个骨扣。
        for dx in (-0.050, 0.050):
            rod(b, (x + dx, -0.536, 0.004), (x + dx * 0.86, -0.532, 0.130), 0.0035,
                _lift(_mul(P["body"], 0.70)))
        rod(b, (x - 0.048, -0.516, 0.142), (x + 0.048, -0.516, 0.142), 0.003,
            _lift(_mul(P["body"], 0.70)))
        rod(b, (x, -0.574, -0.060), (x, -0.508, -0.058), 0.003,
            _lift(_mul(P["body"], 0.70)))
        for tz in (0.024, 0.040, 0.060, 0.080, 0.098, 0.116, 0.134):
            for dx in (-0.0575, 0.0575):
                box(b, (x + dx, -0.536, tz), 0.004, 0.004, 0.006, _lift(P["accent"]))
        for ty, tz in ((-0.508, 0.030), (-0.512, 0.092)):
            box(b, (x, ty, tz), 0.018, 0.012, 0.016, _lift(P["accent"]))
        return

    if tier == "iron":
        # 铁靴：实心鞋头包壳 + 实心后跟片 + 踝箍 + 两道锻打倒角 + 8 颗铆钉。
        cap = [
            (0.126, 0.062, -0.562, -0.514),
            (0.144, 0.061, -0.561, -0.517),
            (0.156, 0.056, -0.560, -0.521),
            (0.164, 0.040, -0.558, -0.525),
            (0.167, 0.012, -0.546, -0.536),
        ]
        _shoe_loft(b, x, cap, _lift(_mul(P["body"], 0.80)), P["trim"], n=8)
        _shoe_loft(b, x, [
            (-0.069, 0.014, -0.545, -0.525),
            (-0.064, 0.040, -0.575, -0.520),
            (-0.056, 0.056, -0.575, -0.512),
            (-0.048, 0.054, -0.575, -0.516),
            (-0.046, 0.014, -0.548, -0.530),
        ], _lift(_mul(P["body"], 0.80)), P["trim"], n=8)
        tube_hoop(b, (x, -0.470, -0.004), (0.0, -1.0, 0.0),
                  [(0.000, 0.062, 0.058), (0.010, 0.065, 0.061), (0.020, 0.061, 0.057)],
                  10, P["trim"])
        for tz, cy, ry, rx in ((0.040, -0.531, 0.032, 0.059), (0.112, -0.538, 0.026, 0.063)):
            tube_hoop(b, (x, cy, tz - 0.006), (0.0, 0.0, 1.0),
                      [(0.000, rx - 0.002, ry - 0.002), (0.006, rx + 0.002, ry + 0.002),
                       (0.012, rx - 0.002, ry - 0.002)], 8, P["trim"])
        # 铆钉落点：dx 原来是常数，但鞋壳是向上收圆的 loft，靠鞋头的环半宽已经
        # 小于 dx，铆钉会落到壳外（ty 有两档还高过鞋面，只改 x 仍会悬空）。
        # 改按 tz 插值鞋体环 / 鞋头包壳 / 鞋口筒的截面，把每颗铆钉坐到最近的壳面
        # 轮廓点上，再沿法线向内压 0.6r（2.4 mm）留内嵌量，始终咬在鞋面上。
        for tz, ty, dx in ((0.020, 0.505, 0.055), (0.060, 0.502, 0.056),
                           (0.104, 0.512, 0.057), (0.150, 0.522, 0.048)):
            seats = []
            for rings in (body, cap):
                s = _shoe_loft_seat(rings, tz, dx, -ty)
                if s is not None:
                    seats.append(s)
            hw = _shoe_cuff_half_width(tz, -ty)
            if hw is not None:
                seats.append((hw - RIVET_INSET, -ty))
            seat_x, seat_y = min(seats, key=lambda s: (s[0] - dx) ** 2 + (s[1] + ty) ** 2)
            for side in (-1.0, 1.0):
                rivet(b, (x + side * seat_x, seat_y, tz), 0.004, P["accent"])
        return

    # 黑曜石：三道叠层甲片（前压后）+ 趾前包边 + 后跟片 + 棱面 + 紫嵌线。
    for (z0, z1, cy, ry, rx) in ((0.006, 0.048, -0.531, 0.033, 0.062),
                                 (0.060, 0.104, -0.536, 0.029, 0.061),
                                 (0.112, 0.152, -0.540, 0.024, 0.059)):
        tube(b, (x, cy, z0), (0.0, 0.0, 1.0),
             [(0.000, rx - 0.003, ry - 0.003), (0.006, rx, ry),
              (z1 - z0 - 0.006, rx, ry), (z1 - z0, rx - 0.004, ry - 0.004)], 8,
             _lift(_mul(P["body"], 1.10)), P["trim"], thick=0.006)
    tube_hoop(b, (x, -0.542, 0.148), (0.0, 0.0, 1.0),
              [(0.000, 0.050, 0.017), (0.010, 0.053, 0.019), (0.016, 0.043, 0.012)],
              8, P["trim"])
    _shoe_loft(b, x, [
        (-0.069, 0.014, -0.545, -0.525),
        (-0.064, 0.044, -0.575, -0.516),
        (-0.056, 0.058, -0.575, -0.508),
        (-0.048, 0.054, -0.575, -0.512),
        (-0.046, 0.014, -0.548, -0.530),
    ], _lift(_mul(P["body"], 0.86)), P["trim"], n=8)
    for side in (-1.0, 1.0):
        rod(b, (x + side * 0.061, -0.535, 0.004), (x + side * 0.060, -0.540, 0.138),
            0.004, P["accent"])
    facet(b, (x, -0.540, 0.166), 0.026, 0.018, 0.008,
          _lift(_mul(P["body"], 1.16)), P["trim"])
    box(b, (x, -0.506, 0.058), 0.020, 0.014, 0.018, _lift(P["accent"]))


BUILDERS = {
    "head": build_head,
    "body": build_body,
    "shoulders": build_shoulders,
    "arms": build_arms,
    "belt": build_belt,
    "legs": build_legs,
    "feet": build_feet,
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
    global LIFT_GAMMA
    LIFT_GAMMA = LIFT_GAMMA_BY_TIER.get(tier, 0.68)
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
