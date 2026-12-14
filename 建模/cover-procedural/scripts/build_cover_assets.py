# -*- coding: utf-8 -*-
"""林下落叶层 / 湿泥壳 覆盖资产生成器（2026-12-02，独立于 world_gen）。

只做两类地表覆盖的**独立资产**，不改 world_gen：
  落叶层  qt_litter_mat_a / qt_litter_mat_b / qt_litter_twigs / qt_litter_rot
  湿泥壳  qt_mud_shell_wet / qt_mud_shell_dry / qt_mud_tread

设计约束（与 scripts/play/cover_litter.gd / cover_mud.gd 一一对应）：
  · 全部四边形、硬边平直着色、顶点色 = 线性色；单件一个材质 QuadVCOL。
  · 落叶资产用**中性暖棕**打底，物种色由实例材质乘子绑定（见 cover_litter.gd），
    资产本身不烘死某个树种。
  · 泥壳资产直接用温带生存色板 F 的 mud_wet / mud_dry / mud_trans，
    局部干湿由几何与逐面色阶表达；+X = 干侧（背水侧），实例按岸法线对齐。
  · min.y 烘到 0，原点水平居中，方便 MultiMesh 贴地。

用法：
  blender -b --factory-startup --python-exit-code 1 --python build_cover_assets.py -- \
      --export D:/游戏/建模/godot/assets/cover \
      --preview D:/游戏/建模/godot/docs/cover_preview
"""

import math
import os
import random
import sys

import bpy
from mathutils import Vector

_HERE = os.path.dirname(os.path.abspath(__file__))
_QUAD_LIB = os.path.join(os.path.dirname(os.path.dirname(_HERE)),
                         "quad-procedural", "scripts")
sys.path.insert(0, _QUAD_LIB)
import quad_lib as Q  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


EXPORT_DIR = arg("--export", r"D:\游戏\建模\godot\assets\quad")
PREVIEW_L = arg("--preview-litter", r"D:\游戏\建模\godot\docs\cover_litter_20261202")
PREVIEW_M = arg("--preview-mud", r"D:\游戏\建模\godot\docs\cover_mud_20261202")
ONLY = [k.strip() for k in arg("--only", "").split(",") if k.strip()]
os.makedirs(EXPORT_DIR, exist_ok=True)
os.makedirs(PREVIEW_L, exist_ok=True)
os.makedirs(PREVIEW_M, exist_ok=True)

TAU = math.tau

# ---------------------------------------------------------------- 色板
# 落叶：中性暖棕，明度三档；物种色由运行时 tint 乘上去。
C_LITTER_D = Q.hexc("#463725")
C_LITTER = Q.hexc("#6B533A")
C_LITTER_L = Q.hexc("#8B6D4C")
C_LEAF_M = Q.hexc("#8C6A45")
C_LEAF_L = Q.hexc("#A9845B")
C_RUST = Q.hexc("#8B5A32")
C_OLIVE = Q.hexc("#6E5A36")
C_LITTER_ROT = Q.hexc("#383023")
C_TWIG = Q.hexc("#5C4733")
C_TWIG_D = Q.hexc("#3E3021")
# 泥：温带生存色板 F（sRGB 0.227/0.176/0.137 等）转成线性后的近似。
C_MUD_WET = Q.hexc("#3A2D23")
C_MUD_DAMP = Q.hexc("#544332")
C_MUD_DRY = Q.hexc("#6C5945")
C_MUD_DARK = Q.hexc("#2B2119")
C_MUD_LIGHT = Q.hexc("#7E6750")

MAT = Q.qmat("QuadVCOL", rough=0.94)


def sh(c, k):
    return tuple(min(1.0, max(0.0, x * k)) for x in c)


def jit(rng, c, amt=0.10):
    return sh(c, rng.uniform(1.0 - amt, 1.0 + amt))


def mix(a, b, t):
    t = max(0.0, min(1.0, t))
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def _center_xz(b):
    xs = [p[0] for p in b.pos]
    zs = [-p[1] for p in b.pos]
    dx = (min(xs) + max(xs)) * 0.5
    dz = (min(zs) + max(zs)) * 0.5
    b.pos = [(p[0] - dx, p[1] + dz, p[2]) for p in b.pos]


# ---------------------------------------------------------------- 基础几何
def _blob(b, rng, cx, cz, rx, rz, yaw, y0, y1, top_fn, side_fn,
          seg=10, jag=0.07, inner=0.46, wob=(0.10, 0.06)):
    """不规则多边形薄板：外环 → 内环 quad 带 + 中心封口 + 倒角侧壁。

    与 quad-procedural 的 _patch_blob 同构，但顶面颜色按面心回调，
    并叠两层低频径向摆动，避免俯视读成一个标准十边形。
    """
    step = TAU / seg
    ph1, ph2 = rng.uniform(0.0, TAU), rng.uniform(0.0, TAU)
    outer = []
    for i in range(seg):
        a = yaw - i * step
        k = (1.0 + rng.uniform(-jag, jag)
             + wob[0] * math.sin(3.0 * a + ph1)
             + wob[1] * math.sin(7.0 * a + ph2))
        k = max(0.55, k)
        outer.append((cx + math.cos(a) * rx * k, cz + math.sin(a) * rz * k))
    ip = [(cx + (p[0] - cx) * 0.965, cz + (p[1] - cz) * 0.965) for p in outer]

    lo = [b.v(p[0], y0, p[1]) for p in outer]
    lip = [b.v(p[0], y1 - 0.014, p[1]) for p in outer]
    hi = [b.v(p[0], y1, p[1]) for p in ip]
    # 中心封口固定 4 角：n4 若等于 seg//2，seg=10/12 时中心是五/六边形，
    # 一个 quad 封不住，会在正中留一个三角洞（实拍为地面绿色透出）。
    # 中心四角与外环同向（顺时针递减）：q 象限的两条边界。
    mid = [b.v(cx + math.cos(yaw - q * math.pi * 0.5) * rx * inner,
               y1,
               cz + math.sin(yaw - q * math.pi * 0.5) * rz * inner)
           for q in range(4)]

    for i in range(seg):
        j = (i + 1) % seg
        mx = (ip[i][0] + ip[j][0] + cx) / 3.0
        mz = (ip[i][1] + ip[j][1] + cz) / 3.0
        q = int((i * step) / (math.pi * 0.5))
        q = max(0, min(3, q))
        b.quad(mid[q], hi[i], hi[j], mid[(q + 1) % 4], top_fn(mx, mz))
    # 建模 XZ 里顺时针 = Blender/Godot 里法线朝上；反过来封口会被背面剔除。
    b.quad(mid[0], mid[1], mid[2], mid[3], top_fn(cx, cz))
    for i in range(seg):
        j = (i + 1) % seg
        b.quad(lip[i], lip[j], hi[j], hi[i], side_fn(i))
        b.quad(lo[i], lo[j], lip[j], lip[i], side_fn(i))


def _leaf_flat(b, x, z, y, ang, ln, w, col, bend=0.012, lift=0.003):
    """菱形单叶（1 quad / 2 tri）：叶柄端、左右缘、叶尖；轻微折角。

    四边形顺序从俯视看是逆时针（法线朝上）：
      base(-0.35L) -> right(+W/2) -> tip(0.65L) -> left(-W/2)
    """
    ca, sa = math.cos(ang), math.sin(ang)

    def P(a, bb, dy):
        return (x + ca * a - sa * bb, y + dy, z + sa * a + ca * bb)

    pts = [P(-0.35 * ln, 0.0, 0.0),
           P(0.65 * ln, 0.0, -bend),
           P(0.12 * ln, w * 0.5, lift),
           P(0.12 * ln, -w * 0.5, lift)]
    v = [b.v(*p) for p in pts]
    b.quad(v[0], v[2], v[1], v[3], col)


def _leaf_fold(b, x, z, y, ang, ln, w, col_top, col_under, lift=0.010):
    """中脊抬起的折叶（4 quad / 8 tri）：左右各两段，叶背压暗。"""
    ca, sa = math.cos(ang), math.sin(ang)
    ts = (-0.35, 0.12, 0.65)
    widths = (0.10, 0.50, 0.06)

    def P(a, bb, zz):
        return (x + ca * a - sa * bb, y + zz, z + sa * a + ca * bb)

    L, C, R = [], [], []
    for t, wf in zip(ts, widths):
        a = t * ln
        hw = w * 0.5 * wf
        C.append(b.v(*P(a, 0.0, lift * (1.0 - abs(t) * 0.5))))
        L.append(b.v(*P(a, -hw, 0.0)))
        R.append(b.v(*P(a, hw, 0.0)))
    # 左半边（叶背）
    b.quad(L[0], C[0], C[1], L[1], col_under)
    b.quad(L[1], C[1], C[2], L[2], col_under)
    # 右半边（叶面）
    b.quad(C[0], R[0], R[1], C[1], col_top)
    b.quad(C[1], R[1], R[2], C[2], col_top)


def _ridge(b, p0, p1, hw, col, up=(0, 1, 0)):
    """细泥脊 / 翘边：四点截面放样成 4 侧面（无端盖，8 tri）。"""
    d = [p1[i] - p0[i] for i in range(3)]
    L = math.sqrt(sum(c * c for c in d)) or 1e-6
    u = tuple(c / L for c in d)
    n = (u[1] * up[2] - u[2] * up[1],
         u[2] * up[0] - u[0] * up[2],
         u[0] * up[1] - u[1] * up[0])
    nl = math.sqrt(sum(c * c for c in n)) or 1e-6
    n = tuple(c / nl for c in n)
    v = (n[1] * u[2] - n[2] * u[1], n[2] * u[0] - n[0] * u[2],
         n[0] * u[1] - n[1] * u[0])
    ring = [(1, 1), (1, -1), (-1, -1), (-1, 1)]
    r0 = [b.v(p0[0] + n[0] * a * hw + v[0] * c * hw,
              p0[1] + n[1] * a * hw + v[1] * c * hw,
              p0[2] + n[2] * a * hw + v[2] * c * hw) for a, c in ring]
    r1 = [b.v(p1[0] + n[0] * a * hw + v[0] * c * hw,
              p1[1] + n[1] * a * hw + v[1] * c * hw,
              p1[2] + n[2] * a * hw + v[2] * c * hw) for a, c in ring]
    for i in range(4):
        j = (i + 1) % 4
        b.quad(r0[i], r0[j], r1[j], r1[i], sh(col, 0.82 if i % 2 else 1.0))


def _scatter(rng, n, rx, rz, power=0.62):
    for _ in range(n):
        a = rng.uniform(0.0, TAU)
        r = rng.uniform(0.0, 1.0) ** power
        yield math.cos(a) * r * rx, math.sin(a) * r * rz


# ---------------------------------------------------------------- 落叶
def build_litter_mat(seed=1, variant="a"):
    """落叶毯垫：两层薄底盘 + 22~26 片大叶 + 7~8 片折叶 + 4~5 根枯枝。

    足迹约 3.4 × 2.9 m，厚 6 cm；面数目标 ≤ 300 tri。
    叶面做大到 0.30~0.55 m，并允许一部分伸出底盘，压住「棕色圆饼」感；
    底色压暗，让叶片成为主读面，而不是让底盘成为主读面。
    """
    rng = random.Random(seed)
    b = Q.QB()
    rx, rz = 1.70, 1.42
    yaw0 = rng.uniform(0.0, TAU)

    def top_base(x, z):
        r = math.sqrt(((x - 0.0) / rx) ** 2 + ((z - 0.0) / rz) ** 2)
        c = mix(C_LITTER_ROT, C_LITTER_D, 1.0 - r * 0.45)
        return jit(rng, c, 0.16)

    def side_base(i):
        return jit(rng, sh(C_LITTER_ROT, 0.88), 0.10)

    _blob(b, rng, 0.0, 0.0, rx, rz, yaw0, 0.0, 0.018, top_base, side_base,
          seg=12, jag=0.10, inner=0.46, wob=(0.10, 0.055))

    def top_upper(x, z):
        c = mix(C_LITTER_D, C_LITTER, 0.45 + x / (rx * 2.4))
        return jit(rng, c, 0.15)

    _blob(b, rng, 0.10, -0.06, rx * 0.76, rz * 0.76, yaw0 + 0.7,
          0.008, 0.032, top_upper, lambda i: jit(rng, sh(C_LITTER_D, 0.80), 0.10),
          seg=10, jag=0.10, inner=0.44, wob=(0.09, 0.05))

    # 大叶：rust / amber / olive / dark 四色混用，先铺一层大叶打底。
    leaf_cols = (C_RUST, C_RUST, C_LEAF_L, C_LEAF_L, C_LEAF_M,
                 C_LITTER, C_OLIVE, C_LITTER_D)
    n_flat = 22 if variant == "a" else 24
    for _ in range(n_flat):
        x, z = next(_scatter(rng, 1, rx * 0.94, rz * 0.90, 0.55))
        ln = rng.uniform(0.30, 0.55)
        w = ln * rng.uniform(0.55, 0.82)
        c = leaf_cols[rng.randrange(len(leaf_cols))]
        _leaf_flat(b, x, z, rng.uniform(0.036, 0.052), rng.uniform(0.0, TAU),
                   ln, w, jit(rng, c, 0.13), bend=rng.uniform(0.004, 0.018))

    # 折叶：中脊抬起，负责近景的叶片厚度。
    for _ in range(7):
        x, z = next(_scatter(rng, 1, rx * 0.80, rz * 0.76, 0.55))
        ln = rng.uniform(0.30, 0.46)
        _leaf_fold(b, x, z, rng.uniform(0.040, 0.054), rng.uniform(0.0, TAU),
                   ln, ln * rng.uniform(0.46, 0.66),
                   jit(rng, C_LEAF_L if rng.random() < 0.6 else C_RUST, 0.12),
                   jit(rng, C_LITTER_D, 0.10),
                   lift=rng.uniform(0.010, 0.018))

    # 边缘叶：伸出底盘，打碎轮廓。
    for _ in range(6):
        a = rng.uniform(0.0, TAU)
        rr = rng.uniform(0.82, 1.06)
        x = math.cos(a) * rx * rr
        z = math.sin(a) * rz * rr
        ln = rng.uniform(0.26, 0.42)
        _leaf_flat(b, x, z, rng.uniform(0.030, 0.044), a + rng.uniform(-0.5, 0.5),
                   ln, ln * rng.uniform(0.50, 0.72),
                   jit(rng, C_RUST if rng.random() < 0.5 else C_LEAF_M, 0.13),
                   bend=0.008)

    # 枯枝：4~5 根，细方块梁，压在叶片上。
    for _ in range(4 if variant == "a" else 5):
        x, z = next(_scatter(rng, 1, rx * 0.84, rz * 0.78, 0.55))
        ang = rng.uniform(0.0, TAU)
        ln = rng.uniform(0.32, 0.58)
        y = rng.uniform(0.050, 0.062)
        p0 = (x - math.cos(ang) * ln * 0.5, y, z - math.sin(ang) * ln * 0.5)
        p1 = (x + math.cos(ang) * ln * 0.5, y + rng.uniform(-0.006, 0.012),
              z + math.sin(ang) * ln * 0.5)
        b.beam(p0, p1, rng.uniform(0.010, 0.016), jit(rng, C_TWIG, 0.14),
               up=(0, 1, 0))

    _center_xz(b)
    return b, "qt_cover_litter_mat_" + variant


def build_litter_twigs(seed=11):
    """枯枝束：5~6 根交叉枯枝 + 2 片残叶；足迹 ~1.3 × 1.0 m，≤ 96 tri。"""
    rng = random.Random(seed)
    b = Q.QB()
    for i in range(6):
        ang = rng.uniform(0.0, TAU)
        ln = rng.uniform(0.35, 0.72)
        cx = rng.uniform(-0.30, 0.30)
        cz = rng.uniform(-0.24, 0.24)
        y = rng.uniform(0.008, 0.030)
        p0 = (cx - math.cos(ang) * ln * 0.5, y, cz - math.sin(ang) * ln * 0.5)
        p1 = (cx + math.cos(ang) * ln * 0.5, y + rng.uniform(-0.012, 0.016),
              cz + math.sin(ang) * ln * 0.5)
        b.beam(p0, p1, rng.uniform(0.010, 0.018),
               jit(rng, C_TWIG if i % 3 else C_TWIG_D, 0.12), up=(0, 1, 0))
    for _ in range(2):
        x, z = next(_scatter(rng, 1, 0.42, 0.34, 0.6))
        ln = rng.uniform(0.14, 0.22)
        _leaf_flat(b, x, z, 0.024, rng.uniform(0.0, TAU), ln,
                   ln * rng.uniform(0.5, 0.7), jit(rng, C_LITTER_ROT, 0.12))
    _center_xz(b)
    return b, "qt_cover_litter_twigs"


def build_litter_rot(seed=21):
    """腐叶堆：暗色小丘 + 8 片湿折叶 + 2 片高光湿斑；足迹 ~0.9 m，≤ 130 tri。"""
    rng = random.Random(seed)
    b = Q.QB()
    rx, rz = 0.46, 0.38

    def top_fn(x, z):
        r = math.sqrt((x / rx) ** 2 + (z / rz) ** 2)
        c = mix(C_LITTER_ROT, C_LITTER_D, 1.0 - r * 0.7)
        return jit(rng, c, 0.10)

    _blob(b, rng, 0.0, 0.0, rx, rz, rng.uniform(0.0, TAU),
          0.0, 0.052, top_fn, lambda i: sh(C_LITTER_ROT, 0.70),
          seg=8, jag=0.09, inner=0.42)
    for _ in range(8):
        x, z = next(_scatter(rng, 1, rx * 0.78, rz * 0.78, 0.62))
        ln = rng.uniform(0.12, 0.20)
        _leaf_fold(b, x, z, rng.uniform(0.060, 0.076), rng.uniform(0.0, TAU),
                   ln, ln * rng.uniform(0.5, 0.7),
                   jit(rng, C_LITTER, 0.12), jit(rng, C_LITTER_ROT, 0.10),
                   lift=rng.uniform(0.006, 0.012))
    for _ in range(2):
        x, z = next(_scatter(rng, 1, rx * 0.55, rz * 0.55, 0.6))
        _leaf_flat(b, x, z, 0.072, rng.uniform(0.0, TAU),
                   rng.uniform(0.10, 0.16), rng.uniform(0.05, 0.09),
                   sh(C_MUD_LIGHT, 0.85), lift=0.001)
    _center_xz(b)
    return b, "qt_cover_litter_rot"


# ---------------------------------------------------------------- 湿泥壳
def _mud_top_fn(rng, cx, cz, rx, yaw, wet, dry):
    def fn(x, z):
        dx, dz = x - cx, z - cz
        ca, sa = math.cos(-yaw), math.sin(-yaw)
        lx = ca * dx - sa * dz
        t = max(0.0, min(1.0, lx / max(rx, 0.001) * 0.5 + 0.5))
        t = t * t * (3.0 - 2.0 * t)
        c = mix(wet, dry, t)
        return jit(rng, c, 0.07)
    return fn


def build_mud_shell(seed=31, variant="wet"):
    """湿/干泥壳：三层错位不规则泥板（外干缘 → 内湿心）+ 细泥纹/裂纹 + 踩踏痕。

    足迹约 3.3 × 2.5 m，厚 7 cm；+X = 干侧。
    不是真「挖一个坑」：低模俯视下，叠高的湿心比叠低更可读，
    外圈干泥缘、内圈湿泥心；湿心顶面再铺水线细泥纹。
    wet ≤ 280 tri / dry ≤ 210 tri。
    """
    rng = random.Random(seed)
    b = Q.QB()
    rx, rz = 1.65, 1.25
    yaw = rng.uniform(-0.15, 0.15)

    if variant == "wet":
        # 外缘：干泥；中层：半干；内芯：湿泥。
        top0 = _mud_top_fn(rng, 0.0, 0.0, rx, yaw, C_MUD_DAMP, C_MUD_DRY)
        top1 = _mud_top_fn(rng, 0.0, 0.0, rx * 0.78, yaw, C_MUD_DAMP, C_MUD_WET)
        top2 = _mud_top_fn(rng, 0.0, 0.0, rx * 0.56, yaw, C_MUD_WET, C_MUD_DAMP)
        _blob(b, rng, 0.0, 0.0, rx, rz, yaw, 0.0, 0.020, top0,
              lambda i: jit(rng, sh(C_MUD_DAMP, 0.95), 0.07),
              seg=12, jag=0.10, inner=0.48, wob=(0.09, 0.05))
        _blob(b, rng, -0.03, 0.02, rx * 0.89, rz * 0.86, yaw + 0.45,
              0.008, 0.032, top1,
              lambda i: jit(rng, sh(C_MUD_DAMP, 0.90), 0.07),
              seg=10, jag=0.10, inner=0.46, wob=(0.08, 0.05))
        _blob(b, rng, 0.05, -0.02, rx * 0.62, rz * 0.60, yaw - 0.40,
              0.018, 0.044, top2,
              lambda i: jit(rng, sh(C_MUD_WET, 0.95), 0.07),
              seg=10, jag=0.09, inner=0.44, wob=(0.07, 0.045))

        # 水线细泥纹：4 排、每排断成 2 段，略弯；不是一根根直棍。
        for k in range(4):
            zz = -0.52 + k * 0.29 + rng.uniform(-0.04, 0.04)
            y = 0.047 + rng.uniform(0.001, 0.005)
            for seg in range(2):
                x0 = -0.88 + seg * 0.52 + rng.uniform(-0.06, 0.06)
                x1 = x0 + rng.uniform(0.28, 0.44)
                z0 = zz + rng.uniform(-0.04, 0.04)
                z1 = z0 + rng.uniform(-0.05, 0.05)
                _ridge(b, (x0, y, z0), (x1, y + rng.uniform(-0.003, 0.004), z1),
                       rng.uniform(0.010, 0.016), sh(C_MUD_WET, 1.30))
        # 湿膜高光：4 条更亮的窄片，读作水膜而不是裂纹。
        for _ in range(4):
            x = rng.uniform(-0.52, 0.36)
            z = rng.uniform(-0.44, 0.44)
            _leaf_flat(b, x, z, 0.049, rng.uniform(-0.15, 0.15),
                       rng.uniform(0.30, 0.55), rng.uniform(0.030, 0.055),
                       sh(C_MUD_LIGHT, 0.82), bend=0.0, lift=0.0)
        # 两处踩踏：脚跟 + 脚掌两块小暗斑 + 一侧翻起的泥唇
        for cx in (-0.42, 0.46):
            cz = rng.uniform(-0.18, 0.18)
            _leaf_flat(b, cx - 0.05, cz, 0.048, rng.uniform(-0.20, 0.20),
                       0.13, 0.09, sh(C_MUD_DARK, 0.92), bend=0.0, lift=0.0)
            _leaf_flat(b, cx + 0.10, cz + 0.02, 0.048, rng.uniform(-0.20, 0.20),
                       0.20, 0.11, sh(C_MUD_DARK, 0.88), bend=0.0, lift=0.0)
            _ridge(b, (cx - 0.15, 0.050, cz - 0.13),
                   (cx + 0.15, 0.052, cz - 0.10), 0.012,
                   sh(C_MUD_DAMP, 1.06))
    else:
        # 干泥：两层干板 + 放射细裂纹 + 翘边 + 干泥块。
        top0 = _mud_top_fn(rng, 0.0, 0.0, rx, yaw, C_MUD_DAMP, C_MUD_DRY)
        top1 = _mud_top_fn(rng, 0.0, 0.0, rx * 0.74, yaw + 0.5, C_MUD_DRY, C_MUD_LIGHT)
        _blob(b, rng, 0.0, 0.0, rx, rz, yaw, 0.0, 0.022, top0,
              lambda i: jit(rng, sh(C_MUD_DAMP, 0.92), 0.07),
              seg=12, jag=0.10, inner=0.48, wob=(0.09, 0.05))
        _blob(b, rng, 0.04, -0.03, rx * 0.84, rz * 0.82, yaw + 0.55,
              0.010, 0.034, top1,
              lambda i: jit(rng, sh(C_MUD_DAMP, 0.88), 0.07),
              seg=10, jag=0.10, inner=0.46, wob=(0.08, 0.05))
        # 细裂纹：不从同一个圆心放射（会读成海星），改为随机起点 + 两段折线。
        for k in range(6):
            a = rng.uniform(0.0, TAU)
            rr = rng.uniform(0.10, 0.60)
            x0 = math.cos(a) * rr
            z0 = math.sin(a) * rr * 0.80
            ang = a + rng.uniform(-0.55, 0.55)
            ln = rng.uniform(0.42, 0.92)
            mx = x0 + math.cos(ang) * ln * 0.52
            mz = z0 + math.sin(ang) * ln * 0.52
            x1 = x0 + math.cos(ang + rng.uniform(-0.35, 0.35)) * ln
            z1 = z0 + math.sin(ang + rng.uniform(-0.35, 0.35)) * ln
            _leaf_flat(b, (x0 + mx) * 0.5, (z0 + mz) * 0.5, 0.036,
                       math.atan2(mz - z0, mx - x0),
                       math.hypot(mx - x0, mz - z0), 0.026,
                       sh(C_MUD_DARK, 0.82), bend=0.0, lift=0.0)
            _leaf_flat(b, (mx + x1) * 0.5, (mz + z1) * 0.5, 0.036,
                       math.atan2(z1 - mz, x1 - mx),
                       math.hypot(x1 - mx, z1 - mz), 0.026,
                       sh(C_MUD_DARK, 0.82), bend=0.0, lift=0.0)
        # 翘边：4 片浅色薄片
        for k in range(4):
            a = rng.uniform(0.0, TAU)
            rr = rng.uniform(0.78, 1.28)
            cx = math.cos(a) * rr
            cz = math.sin(a) * rr * 0.80
            ang = a + rng.uniform(-0.4, 0.4)
            _leaf_flat(b, cx, cz, 0.038, ang, rng.uniform(0.22, 0.36),
                       rng.uniform(0.10, 0.18), jit(rng, C_MUD_LIGHT, 0.08),
                       bend=0.012, lift=0.004)
        # 干泥块：3 个薄楔
        for _ in range(3):
            x, z = next(_scatter(rng, 1, 0.95, 0.72, 0.6))
            _ridge(b, (x - 0.12, 0.038, z), (x + 0.12, 0.042, z + 0.03),
                   0.035, jit(rng, C_MUD_DAMP, 0.08))

    _center_xz(b)
    return b, "qt_cover_mud_shell_" + variant


def build_mud_tread(seed=41):
    """踩踏痕：小片泥板 + 两组浅脚印 + 翻泥脊；足迹 ~0.9 m，≤ 84 tri。"""
    rng = random.Random(seed)
    b = Q.QB()
    rx, rz = 0.46, 0.34

    def top_fn(x, z):
        r = math.sqrt((x / rx) ** 2 + (z / rz) ** 2)
        c = mix(C_MUD_DAMP, C_MUD_DRY, r)
        return jit(rng, c, 0.07)

    _blob(b, rng, 0.0, 0.0, rx, rz, rng.uniform(0.0, TAU),
          0.0, 0.020, top_fn, lambda i: sh(C_MUD_DAMP, 0.92),
          seg=8, jag=0.10, inner=0.42)
    # 两组脚印：脚跟 + 脚掌 + 脚尖，各 1 quad 暗色
    for side in (-1, 1):
        cx = side * 0.15
        cz = rng.uniform(-0.05, 0.05)
        for (ox, oz, ln, w) in ((-0.10, 0.0, 0.10, 0.085),
                                (0.02, 0.0, 0.16, 0.105),
                                (0.16, 0.0, 0.09, 0.075)):
            _leaf_flat(b, cx + ox, cz + oz, 0.022, rng.uniform(-0.12, 0.12),
                       ln, w, sh(C_MUD_DARK, 0.86), bend=0.0, lift=0.0)
        _ridge(b, (cx - 0.12, 0.027, cz - 0.10),
               (cx + 0.12, 0.029, cz - 0.08), 0.010, sh(C_MUD_DAMP, 1.10))
    _center_xz(b)
    return b, "qt_cover_mud_tread"


BUILDERS = [
    ("litter_mat_a", lambda: build_litter_mat(1, "a")),
    ("litter_mat_b", lambda: build_litter_mat(2, "b")),
    ("litter_twigs", build_litter_twigs),
    ("litter_rot", build_litter_rot),
    ("mud_shell_wet", lambda: build_mud_shell(31, "wet")),
    ("mud_shell_dry", lambda: build_mud_shell(32, "dry")),
    ("mud_tread", build_mud_tread),
]


# ---------------------------------------------------------------- 预览
def _preview(png, objs, ground_hex, res=(720, 720), yaw=36.0, pitch=40.0,
             dist=2.25, lens=54.0):
    """中性光预览：地面用给定基色，方便判断覆盖件与地面的明度/色相分离。"""
    sc = bpy.context.scene
    for o in list(bpy.data.objects):
        if o.name.startswith(("Cam", "Sun", "Fill", "PrevGround")) and o not in objs:
            bpy.data.objects.remove(o, do_unlink=True)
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
    ctr = [(mn[i] + mx[i]) * 0.5 for i in range(3)]
    size = max(mx[i] - mn[i] for i in range(3)) or 1.0
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.lens = lens
    d = size * dist
    el = math.radians(pitch)
    ang = math.radians(yaw)
    cam.location = (ctr[0] + d * math.cos(el) * math.sin(ang),
                    ctr[1] - d * math.cos(el) * math.cos(ang),
                    ctr[2] + d * math.sin(el))
    cam.rotation_euler = (Vector(ctr) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sd = bpy.data.lights.new("Sun", type='SUN')
    sd.energy = 4.0
    sd.angle = math.radians(3.0)
    so = bpy.data.objects.new("Sun", sd)
    sc.collection.objects.link(so)
    so.rotation_euler = (math.radians(52), 0, math.radians(42))
    fd = bpy.data.lights.new("Fill", type='SUN')
    fd.energy = 1.7
    fd.angle = math.radians(50.0)
    fo = bpy.data.objects.new("Fill", fd)
    sc.collection.objects.link(fo)
    fo.rotation_euler = (math.radians(-50), 0, math.radians(-128))
    w = bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.44, 0.49, 0.54, 1)
    bg.inputs[1].default_value = 1.15
    bpy.ops.mesh.primitive_plane_add(size=size * 14,
                                     location=(ctr[0], ctr[1], mn[2] - 0.003))
    gp = bpy.context.object
    gp.name = "PrevGround"
    gm = bpy.data.materials.new("Ground")
    gm.use_nodes = True
    gb = gm.node_tree.nodes["Principled BSDF"]
    gc = Q.hexc(ground_hex)
    gb.inputs["Base Color"].default_value = (gc[0], gc[1], gc[2], 1)
    gb.inputs["Roughness"].default_value = 1.0
    gp.data.materials.append(gm)
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.image_settings.file_format = 'PNG'
    for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE", "CYCLES"):
        try:
            sc.render.engine = eng
            break
        except Exception:
            continue
    sc.render.filepath = png
    bpy.ops.render.render(write_still=True)


GROUND = {
    "litter_mat_a": "#3B4933",
    "litter_mat_b": "#3B4933",
    "litter_twigs": "#3B4933",
    "litter_rot": "#34402D",
    "mud_shell_wet": "#474C41",
    "mud_shell_dry": "#474C41",
    "mud_tread": "#474C41",
}


def main():
    # factory-startup 自带默认立方体/灯/相机：不清掉会挡在预览正中间。
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete()
    made = []
    for key, fn in BUILDERS:
        if ONLY and key not in ONLY:
            continue
        b, name = fn()
        # 统一 min.y = 0：MultiMesh 贴地只按原点算，不再依赖各方件的埋深。
        my = min(p[2] for p in b.pos)
        b.pos = [(x, y, z - my) for (x, y, z) in b.pos]
        ob = Q.build(name, b, MAT)
        qn = len(b.q)
        mn = [min(p[i] for p in b.pos) for i in range(3)]
        mx = [max(p[i] for p in b.pos) for i in range(3)]
        print(f"[cover] {key:15s} quads={qn:4d} tris={qn * 2:4d} "
              f"size=({mx[0] - mn[0]:.2f},{mx[1] - mn[1]:.2f},{mx[2] - mn[2]:.2f}) "
              f"y=[{mn[2]:.3f},{mx[2]:.3f}]")
        glb = os.path.join(EXPORT_DIR, name + ".glb")
        ok = Q.export_glb(glb, [ob])
        print(f"[cover] export {glb} ok={ok} bytes={os.path.getsize(glb) if os.path.exists(glb) else 0}")
        # 单件预览：落叶/泥壳分目录，文件名与 GLB 同名。
        pdir = PREVIEW_L if key.startswith("litter") else PREVIEW_M
        png = os.path.join(pdir, name + ".png")
        _preview(png, [ob], GROUND.get(key, "#3A4038"))
        print(f"[cover] preview {png}")
        made.append((key, name, qn * 2))
        # 清场，避免下一件带上地面/相机
        for o in list(bpy.data.objects):
            bpy.data.objects.remove(o, do_unlink=True)
    print(f"[cover] done assets={len(made)} tris={[m[2] for m in made]}")


if __name__ == "__main__":
    main()
