"""简约块面风格 · 样片构建（v2）：纯四边形 + 逐面顶点色 + 全平直着色。
用法：
  blender.exe --background --factory-startup --python build_quad.py -- --preview <dir> --export <dir> [--only tree]
"""
import sys, os, math, random
import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import quad_lib as Q

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


PREVIEW_DIR = arg("--preview", r"D:\游戏\建模\_work\quad\preview")
EXPORT_DIR = arg("--export", r"D:\游戏\建模\_work\quad\out")
ONLY = arg("--only", "")
os.makedirs(PREVIEW_DIR, exist_ok=True)
os.makedirs(EXPORT_DIR, exist_ok=True)

# ── 调色板 ────────────────────────────────────────────────────────
TIMBER_D = Q.hexc("#241809")
TIMBER = Q.hexc("#452E1B")
TIMBER_L = Q.hexc("#6E4E30")
PLASTER = Q.hexc("#D2C7B4")
PLASTER_D = Q.hexc("#B4A995")
STONE = Q.hexc("#6B675E")
STONE_D = Q.hexc("#4C4942")
STONE_L = Q.hexc("#8B877C")
ROOF = Q.hexc("#3A342E")
ROOF_D = Q.hexc("#282320")
ROOF_L = Q.hexc("#4C443C")
LIT = Q.hexc("#FFB25E")
LEAF_D = Q.hexc("#1F2A19")
LEAF = Q.hexc("#2E3D22")
LEAF_M = Q.hexc("#3B4C2A")
LEAF_L = Q.hexc("#4C6034")


def shade(c, k):
    return tuple(min(1.0, x * k) for x in c)


def frustum_rect(b, cx, cz, y0, y1, r0x, r0z, r1x, r1z, col, dx=0.0, dz=0.0):
    A = [(cx - r0x, y0, cz - r0z), (cx + r0x, y0, cz - r0z),
         (cx + r0x, y0, cz + r0z), (cx - r0x, y0, cz + r0z)]
    B = [(cx + dx - r1x, y1, cz + dz - r1z), (cx + dx + r1x, y1, cz + dz - r1z),
         (cx + dx + r1x, y1, cz + dz + r1z), (cx + dx - r1x, y1, cz + dz + r1z)]
    a = [b.v(*p) for p in A]
    c = [b.v(*p) for p in B]
    for i in range(4):
        j = (i + 1) % 4
        b.quad(a[i], c[i], c[j], a[j], col)
    b.quad(a[0], a[3], a[2], a[1], col)
    b.quad(c[0], c[1], c[2], c[3], col)


def slab(b, cx, cz, y0, y1, r0, r1, yaw, col, dx=0.0, dz=0.0, r0z=None, r1z=None):
    """带旋向的矩形台（纯四边形 6 面）：低模树冠/树干的块面单元。"""
    cs, sn = math.cos(yaw), math.sin(yaw)
    a0 = r0
    c0 = r0 if r0z is None else r0z
    a1 = r1
    c1 = r1 if r1z is None else r1z

    def ring(y, aa, cc, ox, oz):
        pts = []
        for (pa, pc) in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            pts.append(b.v(cx + ox + cs * pa * aa - sn * pc * cc,
                           y,
                           cz + oz + sn * pa * aa + cs * pc * cc))
        return pts
    lo = ring(y0, a0, c0, 0.0, 0.0)
    hi = ring(y1, a1, c1, dx, dz)
    for i in range(4):
        j = (i + 1) % 4
        b.quad(lo[i], hi[i], hi[j], lo[j], col)
    b.quad(lo[0], lo[3], lo[2], lo[1], shade(col, 0.80))
    b.quad(hi[0], hi[1], hi[2], hi[3], shade(col, 1.14))


# ══════════════════════════════════════════════════════════════════
# 1) 硬木树（块面归纳：锥方台树干 + 5 团错位冠瓣）
# ══════════════════════════════════════════════════════════════════
def build_tree(seed=7):
    rng = random.Random(seed)
    b = Q.QB()
    # 树干：三段方台，逐段收分并轻微偏斜
    slab(b, 0, 0, -0.45, 0.42, 0.50, 0.44, 0.0, shade(TIMBER_D, 0.92))
    slab(b, 0, 0, 0.42, 2.40, 0.44, 0.34, 0.0, TIMBER, dx=0.02)
    slab(b, 0.02, 0, 2.40, 4.35, 0.34, 0.24, 0.0, shade(TIMBER, 1.10), dx=0.07)
    slab(b, 0.09, 0, 4.35, 5.85, 0.24, 0.15, 0.0, shade(TIMBER, 1.16), dx=0.10)
    # 板根：4 根贴地斜撑（有厚度，不是薄板）
    for i in range(4):
        a = i * math.tau * 0.25 + math.pi * 0.25 + 0.18
        ex, ez = math.cos(a), math.sin(a)
        slab(b, ex * 0.52, ez * 0.52, -0.40, 0.30, 0.20, 0.13, a, shade(TIMBER_D, 0.96),
             dx=ex * 0.16, dz=ez * 0.16, r0z=0.34, r1z=0.20)
    # 主枝：5 根斜方台从树干中段出枝
    fork = []
    for i in range(5):
        a = i * math.tau / 5.0 + 0.35
        rad = 1.55 + rng.uniform(-0.16, 0.16)
        ex, ez = math.cos(a), math.sin(a)
        fork.append((ex * rad, 6.55 + rng.uniform(-0.30, 0.30), ez * rad))
        # 用两段方台拼一根近似斜梁（避免只沿 Y 的柱）
        mx, my, mz = ex * rad * 0.5, 5.25, ez * rad * 0.5
        slab(b, ex * 0.16, ez * 0.16, 4.25, my, 0.20, 0.17, a, shade(TIMBER, 1.02),
             dx=mx - ex * 0.16, dz=mz - ez * 0.16)
        slab(b, mx, mz, my, fork[-1][1], 0.17, 0.12, a, shade(TIMBER, 1.08),
             dx=fork[-1][0] - mx, dz=fork[-1][2] - mz)
    # 冠：3 团互相咬合的立方体球（纯四边形）——读作一整块不规则冠，而不是叠饼
    canopy = [
        (0.00, 7.05, 0.02, 2.32, 1.72, 0.30, LEAF_D),
        (0.86, 7.62, -0.62, 1.62, 1.28, 0.34, LEAF),
        (-0.82, 7.55, 0.66, 1.56, 1.22, 0.34, LEAF_M),
        (0.10, 8.85, -0.08, 1.44, 1.16, 0.32, LEAF_L),
        (-0.06, 9.75, 0.06, 0.92, 0.74, 0.34, LEAF_M),
    ]
    for (cx, cy, cz, rad, sq, amp, col) in canopy:
        i0 = len(b.q)
        b.lump((cx, cy, cz), rad, rng, res=3, squash=sq, amp=amp, col_top=col)
        b.jitter(i0, rng, 0.075)
        b.recolor_height(i0, cy - rad * sq, cy + rad * sq, shade(col, 0.86), shade(col, 1.16))
        b.weld(1e-4)
    return b, "quad_tree"



# ══════════════════════════════════════════════════════════════════
# 2) 小屋（屋脊沿 Z、双坡向 ±X 出大檐、山墙面朝 ±Z）
# ══════════════════════════════════════════════════════════════════
def build_hut(seed=3):
    rng = random.Random(seed)
    b = Q.QB()
    WX, WZ = 1.45, 1.12          # 半宽（X）/ 半深（Z）
    W0, W1 = 0.26, 1.82          # 墙脚 / 檐口高
    RIDGE = 3.10
    OVX, OVZ = 0.55, 0.24        # ±X 出檐 / 山墙出挑
    EAVE = W1 + 0.06
    DX = WX + OVX

    # 石基 + 错缝基石
    b.box(-WX - 0.10, -0.10, -WZ - 0.10, WX + 0.10, 0.17, WZ + 0.10, STONE_D)
    for i in range(5):
        z = -WZ - 0.10 + (i + 0.5) * 2 * (WZ + 0.10) / 5.0
        b.box(-WX - 0.16, 0.17, z - 0.22, -WX - 0.06, W0 + 0.04, z + 0.22,
              shade(STONE, 0.90 + rng.uniform(0, 0.20)))
        b.box(WX + 0.06, 0.17, z - 0.22, WX + 0.16, W0 + 0.04, z + 0.22,
              shade(STONE, 0.90 + rng.uniform(0, 0.20)))

    # 墙芯（灰泥）
    b.box(-WX, W0, -WZ, WX, W1, WZ, PLASTER)

    # 半木构：四角柱 + 三道横槛 + 每开间一根竖棂
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.box(sx * WX - 0.085, W0, sz * WZ - 0.085, sx * WX + 0.085, W1, sz * WZ + 0.085, TIMBER_D)
    for y in (W0 + 0.13, (W0 + W1) * 0.5, W1 - 0.12):
        b.box(-WX, y - 0.07, -WZ - 0.07, WX, y + 0.07, -WZ + 0.02, TIMBER)   # 前
        b.box(-WX, y - 0.07, WZ - 0.02, WX, y + 0.07, WZ + 0.07, TIMBER)     # 后
        b.box(-WX - 0.07, y - 0.07, -WZ, -WX + 0.02, y + 0.07, WZ, TIMBER)   # 左
        b.box(WX - 0.02, y - 0.07, -WZ, WX + 0.07, y + 0.07, WZ, TIMBER)     # 右
    for sx in (-1, 1):
        for zz in (-0.62, 0.62):
            b.box(sx * WX - 0.055, W0, zz - 0.055, sx * WX + 0.055, W1, zz + 0.055, TIMBER)
    # 后墙 / 侧墙的斜撑（半木构特征）
    for sx in (-1, 1):
        b.beam((sx * WX, W0 + 0.30, -0.80), (sx * WX, W1 - 0.20, 0.62), 0.048, TIMBER)

    # 山墙三角（±Z 面），台阶式收分到屋脊
    tri = RIDGE - 0.06 - W1
    steps = [(0.00, 0.34, 1.00), (0.34, 0.66, 0.70), (0.66, 1.00, 0.34)]
    for sz in (-1, 1):
        z0 = sz * WZ - (0.075 if sz < 0 else 0.0)
        z1 = sz * WZ + (0.0 if sz < 0 else 0.075)
        for t0, t1, wf in steps:
            b.box(-WX * wf, W1 + tri * t0, z0, WX * wf, W1 + tri * t1, z1,
                  shade(PLASTER, 1.0 if sz < 0 else 0.93))
        # 山墙外露的封檐板（沿两坡）
        for sx in (-1, 1):
            b.beam((sx * WX, W1 + 0.02, sz * (WZ + 0.06)),
                   (0, RIDGE - 0.02, sz * (WZ + 0.06)), 0.070, TIMBER_D)

    # 门窗（前山墙面 -Z）
    for cx in (-0.80, 0.62):
        w, h = 0.46, 0.52
        cy = (W0 + W1) * 0.5 + 0.02
        b.box(cx - w * 0.5 - 0.06, cy - h * 0.5 - 0.06, -WZ - 0.09,
              cx + w * 0.5 + 0.06, cy + h * 0.5 + 0.06, -WZ + 0.01, TIMBER_D)
        b.box(cx - w * 0.5, cy - h * 0.5, -WZ - 0.075, cx + w * 0.5, cy + h * 0.5, -WZ - 0.060, LIT)
        b.box(cx - 0.028, cy - h * 0.5, -WZ - 0.095, cx + 0.028, cy + h * 0.5, -WZ - 0.055, TIMBER_D)
        b.box(cx - w * 0.5, cy - 0.028, -WZ - 0.095, cx + w * 0.5, cy + 0.028, -WZ - 0.055, TIMBER_D)
        b.box(cx - w * 0.5 - 0.10, cy - h * 0.5 - 0.11, -WZ - 0.13,
              cx + w * 0.5 + 0.10, cy - h * 0.5 - 0.03, -WZ + 0.01, TIMBER)
    b.box(-0.26, W0, -WZ - 0.10, 0.26, W0 + 1.02, -WZ + 0.01, TIMBER_D)
    b.box(-0.20, W0 + 0.03, -WZ - 0.125, 0.20, W0 + 0.96, -WZ - 0.095, shade(TIMBER, 0.80))
    b.box(-0.020, W0 + 0.06, -WZ - 0.135, 0.020, W0 + 0.93, -WZ - 0.120, LIT)
    b.box(0.09, W0 + 0.50, -WZ - 0.150, 0.155, W0 + 0.55, -WZ - 0.120, STONE_L)

    # 屋顶：两片厚斜板（坡向 ±X），带大出檐
    dy = RIDGE - EAVE
    ln = math.hypot(DX, dy)
    c, s = DX / ln, dy / ln
    hz = WZ + OVZ
    for sx in (-1, 1):
        ctr = (sx * DX * 0.5, EAVE + dy * 0.5, 0.0)
        u = (0, 0, 1)
        v = (-sx * c, s, 0)
        n = (-s, -sx * c, 0)
        tcol = ROOF if sx > 0 else shade(ROOF, 1.08)
        b.boxin(ctr, u, v, n, -hz, hz, -ln * 0.5, ln * 0.5, -0.070, 0.070, tcol)
        # 顺坡瓦楞（沿 Z 均布，走向与坡向一致）
        for i in range(6):
            zz = -hz + 0.14 + i * (2 * hz - 0.28) / 5.0
            b.boxin(ctr, u, v, n, zz - 0.052, zz + 0.052, -ln * 0.5, ln * 0.5,
                    0.060, 0.100, shade(ROOF_L if sx > 0 else ROOF, 0.98))
        # 檐口封板
        b.boxin((sx * (DX + 0.02), EAVE - 0.04, 0.0), u, v, n,
                -hz, hz, -0.055, 0.055, -0.10, 0.06, ROOF_D)
    # 屋脊压条
    b.box(-0.16, RIDGE - 0.02, -hz - 0.03, 0.16, RIDGE + 0.12, hz + 0.03, ROOF_D)
    # 山墙檐口（Z 端）压条
    for sz in (-1, 1):
        for sx in (-1, 1):
            b.beam((sx * DX, EAVE - 0.02, sz * (hz - 0.03)), (0, RIDGE + 0.04, sz * (hz - 0.03)),
                   0.055, ROOF_D)

    # 烟囱（穿出右坡）
    b.box(0.86, RIDGE - 0.92, -0.20, 1.22, RIDGE + 0.44, 0.16, STONE)
    b.box(0.815, RIDGE + 0.44, -0.245, 1.265, RIDGE + 0.55, 0.205, STONE_L)
    b.box(0.90, RIDGE + 0.55, -0.16, 1.18, RIDGE + 0.58, 0.12, shade(STONE_D, 0.70))

    # 台阶 + 门廊小柱
    b.box(-0.36, -0.09, -WZ - 0.46, 0.36, 0.06, -WZ + 0.01, STONE)
    b.box(-0.32, -0.15, -WZ - 0.70, 0.32, -0.09, -WZ - 0.03, STONE_D)
    for sx in (-1, 1):
        b.box(sx * 0.44 - 0.05, 0.06, -WZ - 0.44, sx * 0.44 + 0.05, 1.34, -WZ - 0.34, TIMBER_D)
    b.boxin((0.0, 1.42, -WZ - 0.39), (1, 0, 0), (0, 1, 0), (0, 0, 1),
            -0.52, 0.52, -0.06, 0.06, -0.11, 0.11, ROOF_D)
    return b, "quad_hut"



def hexa(b, pts, col, face_shade=(0.86, 1.00, 1.10, 0.94, 1.18, 0.80)):
    """不规则六面体：8 个角点 + 6 个四边形面（纯四边，硬边块状石头）。"""
    v = [b.v(*p) for p in pts]
    # 底面 0-3（逆时针俯视），顶面 4-7
    faces = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
             (3, 7, 6, 2), (0, 4, 7, 3), (1, 2, 6, 5)]
    for f, k in zip(faces, face_shade):
        b.quad(v[f[0]], v[f[1]], v[f[2]], v[f[3]], shade(col, k))


def block_pts(cx, cz, y0, y1, rx, rz, yaw, rng, jag=0.20, lean=(0.0, 0.0), top=1.0):
    cs, sn = math.cos(yaw), math.sin(yaw)
    out = []
    for (sx, sz, yy, tp, ln) in ((-1, -1, y0, 1.0, 0.0), (1, -1, y0, 1.0, 0.0),
                                 (1, 1, y0, 1.0, 0.0), (-1, 1, y0, 1.0, 0.0),
                                 (-1, -1, y1, top, 1.0), (1, -1, y1, top, 1.0),
                                 (1, 1, y1, top, 1.0), (-1, 1, y1, top, 1.0)):
        jx = rng.uniform(-jag, jag) * rx
        jz = rng.uniform(-jag, jag) * rz
        jy = rng.uniform(-jag, jag) * (y1 - y0) * 0.30
        lx = rx * sx * tp + jx + lean[0] * ln
        lz = rz * sz * tp + jz + lean[1] * ln
        out.append((cx + cs * lx - sn * lz, yy + jy, cz + sn * lx + cs * lz))
    return out


# ══════════════════════════════════════════════════════════════════
# 3) 巨石（3 个不规则六面体 + 碎石，纯四边形硬边）
# ══════════════════════════════════════════════════════════════════
def build_rock(seed=11):
    rng = random.Random(seed)
    b = Q.QB()
    # 主石：两段错轴叠合（下宽上窄、上段整体偏斜并转轴）→ 剪影不再是方盒
    hexa(b, block_pts(-0.10, 0.06, -0.60, 0.72, 1.16, 0.94, 0.26, rng,
                      jag=0.13, lean=(0.14, -0.10), top=0.86), shade(STONE, 0.94))
    hexa(b, block_pts(0.34, -0.16, 0.60, 1.46, 0.82, 0.70, -0.62, rng,
                      jag=0.16, lean=(-0.22, 0.16), top=0.58), STONE)
    # 左前突出一块矮墩（打破对称）
    hexa(b, block_pts(-1.02, -0.52, -0.42, 0.32, 0.52, 0.44, 1.05, rng,
                      jag=0.18, lean=(0.10, 0.06), top=0.74), shade(STONE_D, 1.12))
    # 右后肩石
    hexa(b, block_pts(1.16, 0.64, -0.34, 0.66, 0.48, 0.42, -0.34, rng,
                      jag=0.20, lean=(-0.06, 0.10), top=0.66), shade(STONE, 0.86))
    # 顶部碎石
    hexa(b, block_pts(0.62, -0.04, 1.32, 1.62, 0.20, 0.18, 0.9, rng,
                      jag=0.24, top=0.55), shade(STONE, 1.14))
    # 地面碎石（有厚度，散落在脚下）
    for i in range(4):
        a = rng.uniform(0, math.tau)
        r = rng.uniform(1.32, 1.84)
        s = rng.uniform(0.10, 0.16)
        hexa(b, block_pts(math.cos(a) * r, math.sin(a) * r, -0.04, s * 1.8,
                          s, s * 0.84, a, rng, jag=0.16, top=0.74),
             shade(STONE, 0.84 + rng.uniform(0, 0.26)))
    return b, "quad_rock"



# ══════════════════════════════════════════════════════════════════
# 4) 地面片（草坪 + 土路 + 石块，块面分层）
# ══════════════════════════════════════════════════════════════════
def build_ground(seed=5):
    rng = random.Random(seed)
    b = Q.QB()
    N, S = 4, 3.0
    step = S / N
    # 用低频噪声决定草/土/苔的分布，避免纯随机噪点
    def field(x, z, f, ph):
        return math.sin(x * f + ph) * math.cos(z * f * 1.17 - ph * 0.6)

    for i in range(N):
        for j in range(N):
            x0 = -S * 0.5 + i * step
            z0 = -S * 0.5 + j * step
            f = field(x0, z0, 1.9, 0.7)
            g = field(x0, z0, 4.3, 2.4)
            if f + g * 0.35 > 0.42:
                col = shade(TIMBER_L, 0.38 + rng.uniform(0, 0.10))   # 土
            elif f < -0.46:
                col = shade(LEAF_D, 0.92 + rng.uniform(0, 0.16))      # 深苔
            elif g > 0.30:
                col = shade(STONE, 0.68 + rng.uniform(0, 0.14))       # 碎石地
            else:
                col = shade(LEAF_M, 0.88 + rng.uniform(0, 0.22))      # 草
            h = rng.uniform(-0.012, 0.014)
            b.quad(b.v(x0, h, z0), b.v(x0 + step, h, z0),
                   b.v(x0 + step, h, z0 + step), b.v(x0, h, z0 + step), col)
    # 少量凸起石与草丛块
    for i in range(5):
        a = rng.uniform(0, math.tau)
        r = rng.uniform(0.25, 1.32)
        x, z = math.cos(a) * r, math.sin(a) * r
        s = rng.uniform(0.08, 0.15)
        b.box(x - s, -0.02, z - s, x + s, s * 0.9, z + s,
              shade(STONE, 0.78 + rng.uniform(0, 0.30)))
    for i in range(6):
        a = rng.uniform(0, math.tau)
        r = rng.uniform(0.15, 1.35)
        x, z = math.cos(a) * r, math.sin(a) * r
        s = rng.uniform(0.06, 0.11)
        b.box(x - s, 0.0, z - s, x + s, s * 1.7, z + s,
              shade(LEAF_L, 0.84 + rng.uniform(0, 0.24)))
    return b, "quad_ground"


BUILDERS = [("tree", build_tree), ("hut", build_hut), ("rock", build_rock), ("ground", build_ground)]

bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete()
mat = Q.qmat("QuadVCOL", rough=0.92)

made = []
for key, fn in BUILDERS:
    if ONLY and ONLY != key:
        continue
    b, name = fn()
    ob = Q.build(name, b, mat)
    qn = len(b.q)
    mn = [min(p[i] for p in b.pos) for i in range(3)]
    mx = [max(p[i] for p in b.pos) for i in range(3)]
    print(f"[build] {key:7s} quads={qn:5d} tris={qn*2:5d} verts={len(b.pos):6d} "
          f"size=({mx[0]-mn[0]:.2f},{mx[1]-mn[1]:.2f},{mx[2]-mn[2]:.2f})")
    made.append((key, ob))

# 逐个资产单独出图（其余 hide_render，避免全部叠在原点）
for i, (key, ob) in enumerate(made):
    for j, (_, other) in enumerate(made):
        other.hide_render = (i != j)
    for tag, yaw, pitch, dist in (("a", 34, 14, 2.35), ("b", 118, 10, 2.35), ("c", 0, 26, 2.45)):
        png = os.path.join(PREVIEW_DIR, f"quad_{key}_{tag}.png")
        Q.preview(png, [ob], res=(560, 680), yaw=yaw, pitch=pitch, dist=dist)
        print(f"[preview] {png}")
for _, ob in made:
    ob.hide_render = False

for key, ob in made:
    glb = os.path.join(EXPORT_DIR, f"quad_{key}.glb")
    ok = Q.export_glb(glb, [ob])
    s = os.path.getsize(glb) if os.path.exists(glb) else 0
    print(f"[export] {glb} ok={ok} bytes={s}")
