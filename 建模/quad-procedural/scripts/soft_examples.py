"""柔和化对照样例（一次性，不写基线）。

只重建 3 件的 B 变体（剪影软化）到临时目录 godot/soft_build/：
  qt_grass_dry_soft.glb / qt_rock_b_soft.glb / qt_tree_conifer_soft.glb

刻意不改 assets/quad 下的 54 件基线：先把 sys.argv 改成
「--export <临时目录> --only __none__」再 import build_quad_set，
模块级构建循环一件都不会跑，只借用它的色板/助手/导出函数。

用法：
  blender.exe --background --factory-startup --python soft_examples.py
"""
import sys, os, math, random

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
OUT = r"D:\游戏\建模\godot\soft_build"
os.makedirs(OUT, exist_ok=True)

sys.argv = [os.path.join(HERE, "build_quad_set.py"), "--",
            "--export", OUT, "--only", "__none__"]
import build_quad_set as B
import quad_lib as Q

sh = B.sh
F, L = B.F, B.L


# ══════════════════════════════════════════════════════════════════
# 1. 草：叶身 3 段折线 → 5 段（4 quad），末段收成尖；穗杆不动
# ══════════════════════════════════════════════════════════════════
def _blade_soft(b, x, z, h, w, ox, oz, cols, k0):
    """一片弯草叶：5 停靠点 / 4 段。

    与 `_plant_blade_dry` 的差别只在「边被切短了」：
      * 原 3 段：0 → 0.42(k0) → 0.78(1.00) → 1.00(0.90)，每段都是一条 15 cm 的长直边；
      * 现 5 停靠点：0 → 0.30 → 0.56 → 0.82 → 1.00，单段最长 8 cm；
      * 第 2 停靠点压到弦线以下（0.62·k0，弦是 0.714·k0）→ 叶根先立后弯，
        第 3 停靠点抬到弦线以上（k0+0.42(1−k0)）→ 中段鼓出，整条是 S 弧不是折线；
      * 宽度 1.00/0.86/0.64/0.30/0.05 → 叶尖是锥形收口，不再是 3.6 mm 的平切端。
    最高点仍落在 1.00·h（t=0.82），总高与落地高度都不变。
    """
    Ln = math.hypot(ox, oz)
    px, pz = (-oz / Ln, ox / Ln) if Ln > 1e-6 else (1.0, 0.0)
    stops = ((0.00, 0.000, 1.00),
             (0.30, 0.62 * k0, 0.86),
             (0.56, k0 + 0.42 * (1.0 - k0), 0.64),
             (0.82, 1.000, 0.30),
             (1.00, 0.900, 0.05))
    prev = None
    for k, (t, hy, wk) in enumerate(stops):
        bx = x + ox * (t ** 1.8)
        bz = z + oz * (t ** 1.8)
        by = -0.03 + (h + 0.03) * hy
        wi = w * wk
        a = b.v(bx - px * wi, by, bz - pz * wi)
        c = b.v(bx + px * wi, by, bz + pz * wi)
        if prev is not None:
            b.quad(prev[0], prev[1], c, a, cols[k - 1])
        prev = (a, c)


def build_grass_dry_soft(seed=45):
    rng = random.Random(seed)
    b = Q.QB()
    cols = (sh(B.C_DRY_M, 0.84), sh(B.C_DRY_M, 0.93),
            sh(B.C_DRY_M, 1.01), sh(B.C_DRY_M, 1.07))
    pts = []
    for _ in range(13):
        a = rng.uniform(0, math.tau)
        r = rng.uniform(0.0, 0.26)
        hh = 0.46 * rng.uniform(0.55, 1.18)
        w = 0.026 * rng.uniform(0.72, 1.25)
        lean = rng.uniform(-0.24, 0.24)
        pts.append([a, r, hh, w, lean])
    hmax = max(p[2] for p in pts)
    rank = {k: i for i, k in enumerate(
        sorted(range(13), key=lambda k: pts[k][1]))}
    for k, (a, r, hh, w, lean) in enumerate(pts):
        s = rank[k] / 12.0
        hh = hmax * (1.00 - 0.40 * s)
        x, z = math.cos(a) * r, math.sin(a) * r
        bend = 0.7 + 1.0 * s
        tx = x * 1.04 + lean * hh * 0.6 * bend
        tz = z * 1.04 + lean * hh * 0.30 * bend
        k0 = 0.44 + 0.24 * (((k * 37 + 7) % 11) / 10.0)
        _blade_soft(b, x, z, hh, w, tx - x, tz - z, cols, k0)
    # 抽穗：与基线完全一致（两段细秆 + 4 棱纺锤穗头）
    for i in range(4):
        a = rng.uniform(0, math.tau)
        hh = 0.50 * rng.uniform(1.02, 1.22)
        x1, z1 = math.cos(a) * 0.11, math.sin(a) * 0.11
        xm, zm = math.cos(a) * 0.068, math.sin(a) * 0.068
        b.beam((math.cos(a) * 0.028, 0.0, math.sin(a) * 0.028),
               (xm, hh * 0.56, zm), 0.009, sh(B.C_DRY_M, 0.94))
        b.beam((xm, hh * 0.56, zm), (x1, hh, z1), 0.007,
               sh(B.C_DRY_M, 1.00))
        B._char_tube(b, ((x1, hh - 0.090, z1), (x1, hh - 0.035, z1),
                         (x1, hh + 0.020, z1)),
                     (0.006, 0.016, 0.007), sh(B.C_DRY_M, 1.02), seg=4,
                     cap0=True, cap1=True)
    return b, "qt_grass_dry_soft"


# ══════════════════════════════════════════════════════════════════
# 2. 岩石：竖直长边拆成三段（腰），顶环倒 3 cm 角
# ══════════════════════════════════════════════════════════════════
def _mass_soft(b, cx, cz, y0, y1, rx, rz, yaw, col, rng, seg=8,
               top_var=0.16, jag=0.09, inner=0.18, lean=(0.0, 0.0),
               taper=1.0, bulge=1.045, chamfer=0.030):
    """`_fractured_mass` 的软化版：多一圈腰环 + 顶棱倒角。

    * 侧壁拆成 底→腰→肩 两段：腰环外扩 4.5% 且 y 有 ±3.5% 的抖动，
      原来那条 0.9~1.2 m 的笔直竖棱断成两段带弧的短边；
    * 顶部不再是一条棱直接翻到断口面：在 y1−3 cm 处留一圈满径环，
      再收到 0.94·taper 的顶环 —— 3 cm 高、1.5~4 cm 深的倒角带。
    * 顶面仍是 8 片参差断口 + 中心封口，色阶公式原样沿用。
    """
    cs, sn = math.cos(yaw), math.sin(yaw)
    span = y1 - y0
    ym = y0 + span * 0.52
    # 每列只抽一次 jag（与基线一致）：各环共用同一个径向抖动，
    # 竖棱才对得齐、bbox 也只在腰环那 2% 上变一点。
    cols_j = [(i / seg * math.tau, 1.0 + rng.uniform(-jag, jag))
              for i in range(seg)]
    rings = []
    for (yy, sc, jit) in ((y0, 1.00, 0.0), (ym, bulge, 0.035),
                          (y1 - chamfer, taper, 0.0)):
        # lean 按高度比例分摊到每一环：基线是「一圈墙从底直接斜到顶」，
        # 若只有顶环吃 lean，倒角带就变成一块 3 cm 高、20 cm 宽的几乎水平的
        # 薄檐 —— 剪影上是一根横着翘出去的尖刺，比原版更硬。
        t = max(0.0, min(1.0, (yy - y0) / span))
        lx0, lz0 = lean[0] * t, lean[1] * t
        row = []
        for i, (a, jr) in enumerate(cols_j):
            lx, lz = math.cos(a) * rx * jr * sc, math.sin(a) * rz * jr * sc
            if jit:
                sc2 = 1.0 + rng.uniform(-0.02, 0.02)
                lx, lz = lx * sc2, lz * sc2
            dy = rng.uniform(-jit, jit) * span if jit else 0.0
            row.append(b.v(cx + lx0 + cs * lx - sn * lz, yy + dy,
                           cz + lz0 + sn * lx + cs * lz))
        rings.append(row)
    # 顶环：参差顶边 + lean 偏移 + 倒角内收 6%
    # 两处收口，都是为了不让剪影长出"角"：
    #   1) 径向参差只保留 55%（原样继承 cols_j 时，外凸的那一列会一路顶到顶环）；
    #   2) 顶边高度做坡度限制：相邻顶点高差最多 5 cm，超了就沿环来回压几遍。
    #      原来单点可以比左右高 0.3 m，剪影上就是一根细长的尖角 —— 那是更硬不是更软。
    raw = []
    for i, (a, jr) in enumerate(cols_j):
        jr_t = 1.0 + (jr - 1.0) * 0.55
        lx = math.cos(a) * rx * jr_t * taper * 0.94
        lz = math.sin(a) * rz * jr_t * taper * 0.94
        raw.append((lx, lz, y1 + rng.uniform(-top_var, top_var) * 0.75))
    tyv = [r[2] for r in raw]
    limit = 0.11
    for _ in range(6):
        for i in range(seg):
            j, k = (i + 1) % seg, (i - 1) % seg
            hi = max(tyv[j], tyv[k]) - limit
            lo = min(tyv[j], tyv[k]) + limit
            tyv[i] = min(max(tyv[i], lo), hi)
    # 下界：顶环必须仍高于肩环（y1−chamfer）。压坡时若整圈被压到肩环以下，
    # 侧壁最后一段就成了倒扣的漏斗、顶盖落到边沿之下 —— 俯视会直接看进空腔。
    floor_y = y1 - chamfer + 0.020
    tyv = [max(v, floor_y) for v in tyv]
    top, tops = [], []
    for i in range(seg):
        lx, lz, _ = raw[i]
        ty = tyv[i]
        top.append(b.v(cx + lean[0] + cs * lx - sn * lz, ty,
                       cz + lean[1] + sn * lx + cs * lz))
        tops.append(ty)
    rings.append(top)
    # 三段侧壁：按朝向取明度（沿用 revolve 的 0.74~1.24 公式）
    for band in range(3):
        lo, hi = rings[band], rings[band + 1]
        for i in range(seg):
            j = (i + 1) % seg
            a = (i + 0.5) / seg * math.tau
            lit = 0.74 + 0.50 * (0.5 + 0.5 * math.cos(a - 3.927))
            if band == 2:
                lit = min(1.24, lit + 0.12)   # 倒角面朝上，亮一档
            b.quad(lo[i], hi[i], hi[j], lo[j], sh(col, lit))
    # 顶盖中心抬到整圈最高点之上 3.5 cm：倒角带把顶边压成了一圈略高的"唇"，
    # 若盖心只比平均高一点，太阳会从唇上把阴影投到盖面上，俯视读成一个凹坑。
    cy = max(tops) + 0.035
    ctr = []
    for i in range(seg):
        a = i / seg * math.tau
        ctr.append(b.v(
            cx + lean[0] + cs * math.cos(a) * rx * inner * taper
            - sn * math.sin(a) * rz * inner * taper,
            cy,
            cz + lean[1] + sn * math.cos(a) * rx * inner * taper
            + cs * math.sin(a) * rz * inner * taper))
    for i in range(seg):
        j = (i + 1) % seg
        k = 0.86 + 0.42 * (0.5 + 0.5 * math.cos((i + 0.5) / seg * math.tau - 3.927))
        b.quad(top[i], top[j], ctr[j], ctr[i], sh(col, k))
    ccx = sum(b.pos[v][0] for v in ctr) / seg
    ccy = sum(-b.pos[v][1] for v in ctr) / seg
    ccz = sum(b.pos[v][2] for v in ctr) / seg
    ci = b.v(ccx, ccz, ccy)
    for i in range(0, seg, 2):
        b.quad(ci, ctr[(i + 2) % seg], ctr[(i + 1) % seg], ctr[i],
               sh(col, 0.72))


def build_rock_b_soft(seed=31):
    rng = random.Random(seed)
    b = Q.QB()
    _mass_soft(b, -0.40, 0.06, -0.30, 1.06, 0.43, 0.78, 0.10, B.C_STONE_W, rng,
               seg=8, top_var=0.20, jag=0.14, lean=(-0.10, 0.05), taper=0.62)
    _mass_soft(b, 0.40, -0.06, -0.30, 0.84, 0.43, 0.74, -0.08,
               sh(B.C_STONE_W, 0.96), rng,
               seg=8, top_var=0.18, jag=0.14, lean=(0.10, -0.05), taper=0.66)
    _mass_soft(b, 0.02, -0.10, 0.62, 1.46, 0.40, 0.32, 0.42,
               sh(B.C_STONE_W, 1.04), rng,
               seg=8, top_var=0.22, jag=0.15, lean=(0.16, 0.12), taper=0.55)
    _mass_soft(b, -0.76, -0.56, -0.24, 0.22, 0.22, 0.24, 0.60,
               sh(B.C_STONE_W_D, 1.10), rng, seg=6, top_var=0.08, jag=0.22,
               taper=0.55)
    _mass_soft(b, 0.72, 0.56, -0.24, 0.28, 0.24, 0.26, -0.50,
               sh(B.C_STONE_W, 1.06), rng, seg=6, top_var=0.09, jag=0.22,
               taper=0.58)
    B._center_xz(b)
    return b, "qt_rock_b_soft"


# ══════════════════════════════════════════════════════════════════
# 3. 针叶树：叶盘边缘倒角 + 针簇末端锥形收尖
# ══════════════════════════════════════════════════════════════════
def _disc_soft(b, y, r_out, col, cx=0.0, cz=0.0, r_in=0.30, rise=0.20,
               drop=0.24, seg=8, scallop=0.045, cap_top=None):
    """叶盘：把「盘缘」那条 90° 折棱拆成 2 cm 高、4 cm 深的倒角带。

    原剖面 3 环（内收底 → 盘缘 → 上收），盘缘处两层锥面直接对折；
    这里在盘缘下方 18 mm 加一环 0.985·r 的过渡环，折角被摊到两条短边上。
    """
    B.revolve(b, [(y - drop, r_out * 0.12),
                  (y + 0.004, r_out * 0.985),
                  (y + 0.022, r_out),
                  (y + rise, r_out * r_in)],
              col, seg=seg, cx=cx, cz=cz,
              cols=[sh(col, 0.86), sh(col, 0.95), col],
              kr=lambda i: 1.0 + (scallop if i % 2 else -scallop * 0.55),
              cap_top=cap_top)


def _layers_soft(b, rng, y_bot, y_top, radii, bands, seg=8):
    n = len(radii)
    step = (y_top - y_bot) / max(1.0, n - 1.0)
    for li, r_out in enumerate(radii):
        cy = y_bot + li * step
        base = bands[li]
        _disc_soft(b, cy, r_out * 0.99, base, seg=seg,
                   cap_top=(sh(base, 1.02) if li == n - 1 else None))
        for kk in range(7):
            a = math.tau * kk / 7 + li * 0.47 + rng.uniform(-0.08, 0.08)
            ca, sa = math.cos(a), math.sin(a)
            rad = r_out * rng.uniform(1.00, 1.05)
            mid = rad * 0.52
            droop = rng.uniform(0.28, 0.40)
            hw = rng.uniform(0.15, 0.20)
            p0 = (ca * 0.10, cy + 0.22, sa * 0.10)
            p1 = (ca * mid, cy + 0.05, sa * mid)
            # 外段：原来是一条等宽直梁（末端 2×hw 的平切面），
            # 换成 0.82·hw → 0.014 的 4 棱锥，末端是 2.8 cm 的尖；
            # 尖端再压低 18% 的下垂量，让折线在两个关节处各弯一次。
            p2 = (ca * rad, cy - droop * 1.18, sa * rad)
            b.beam(p0, p1, hw, sh(base, F))
            B._char_tube(b, (p1, p2), (hw * 0.82, 0.014), sh(base, L),
                         seg=4, cap0=False, cap1=True)


def build_tree_conifer_soft(seed=202):
    rng = random.Random(seed)
    b = Q.QB()
    H = 9.6
    B._tree_trunk8(b, H - 0.57, 0.34, 0.16, y0=-0.06, segs=5, lean=0.05,
                   flare=1.35,
                   cols=[sh(B.C_BARK, 0.88), B.C_BARK, sh(B.C_BARK, 0.94),
                         B.C_BARK, sh(B.C_BARK, 1.06)], top_cap=True)
    bands = [sh(B.C_LEAF, 0.92)] * 3 + [B.C_LEAF] * 3 + [sh(B.C_LEAF, 1.08)] * 2
    rb = [0.55 + 2.05 * (1.0 - li / 7.0) ** 0.92 for li in range(8)]
    radii = [rb[0] * 0.88, rb[1] * 1.12] + rb[2:]
    _layers_soft(b, rng, 2.55, H - 0.75, radii, bands)
    ty = H - 0.60
    for kk in range(5):
        a = math.tau * kk / 5 + 0.3
        ca, sa = math.cos(a), math.sin(a)
        b.beam((ca * 0.05, ty, sa * 0.05), (ca * 0.32, ty - 0.38, sa * 0.32),
               0.12, sh(B.C_LEAF, 1.08))
    b.weld(1e-4)
    B._center_xz(b)
    return b, "qt_tree_conifer_soft"


# ══════════════════════════════════════════════════════════════════
BUILD = [build_grass_dry_soft, build_rock_b_soft, build_tree_conifer_soft]

for fn in BUILD:
    b, name = fn()
    ob = Q.build(name, b, B.MAT)
    qn = len(b.q)
    mn = [min(p[i] for p in b.pos) for i in range(3)]
    mx = [max(p[i] for p in b.pos) for i in range(3)]
    glb = os.path.join(OUT, name + ".glb")
    ok = Q.export_glb(glb, [ob])
    print(f"[soft] {name:22s} quads={qn:5d} tris={qn*2:5d} verts={len(b.pos):6d} "
          f"size=({mx[0]-mn[0]:.2f},{mx[2]-mn[2]:.2f},{mx[1]-mn[1]:.2f}) "
          f"y=[{mn[2]:.3f},{mx[2]:.3f}] ok={ok}")
print("[soft] done")
