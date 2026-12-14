"""倒木 / 枯木 / 树桩 / 枯枝堆生成器 — 异世界风 · 饥荒描边风 · 纯 bpy 管线。

林地地面叙事资产：饥荒里满地都是的枯木元素。5 个资产：

    log         倒木（横放枯干，两端断口）
    broken_log  断木（中段断裂错位）
    stump       树桩（直立短桩 + 木色断口 + 外张根）
    log_mossy   苔藓倒木（倒木 + 苔斑覆盖）
    branch_pile 枯枝堆（粗细枯枝交叉堆叠）

运行
====
    blender --background --factory-startup --python game_deadwood.py -- --all [--seed 1]
    blender --background --factory-startup --python game_deadwood.py -- --variant stump 7 --export out.glb
"""

import copy
import importlib.util
import math
import os
import random
import sys
import time

import bpy

# ---- 共享设施：草管线（MeshBatch/材质/描边/渲染） + 灌木枝干（stem_geo）
_HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location(
    "game_grass", os.path.join(_HERE, "game_grass.py"))
gg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gg)
_spec2 = importlib.util.spec_from_file_location(
    "game_shrub", os.path.join(_HERE, "game_shrub.py"))
gs = importlib.util.module_from_spec(_spec2)
_spec2.loader.exec_module(gs)

# ================================================================ 基础参数

BASE_PARAMS = dict(
    log_len=(2.2, 2.9),       # 倒木长度（米）
    log_r=(0.28, 0.40),       # 倒木基部半径
    seg=12,                   # 轴向分段
    sides=10,                 # 圆周分段
    bark_jitter=0.06,         # 半径径向抖动（过大会让反壳自交出黑斑）
    bark_grooves=4,           # 树皮纵向沟槽条数（0 = 关；3~5 与 sides=10 匹配）
    bark_groove_amp=0.13,     # 沟槽深度（相对半径，只削不鼓）
    stump_h=(0.42, 0.66),     # 树桩高
    stump_r=(0.24, 0.34),     # 树桩半径
    root_n=(4, 6),            # 树桩外张根数
    stub_n=(1, 2),            # 倒木断枝桩数（每段）
    moss_n=(4, 7),            # 苔斑数
    twig_n=(10, 14),          # 枯枝堆细枝数
    outline_wood=0.0100,      # 枯干描边（粗干需粗边）
    outline_cap=0.0060,       # 断口端盖描边（细一档，避免与侧壳交叠黑斑）
    outline_twig=0.0035,      # 细枝描边
    outline_moss=0.0060,      # 苔斑描边
)

VARIANTS = dict(
    log=dict(label="倒木", kind="log", moss_p=0.10),
    broken_log=dict(label="断木", kind="log", broken=True, moss_p=0.05),
    stump=dict(label="树桩", kind="stump"),
    log_mossy=dict(label="苔藓倒木", kind="log", broken=False, moss_p=1.0,
                   moss_n=(7, 10)),
    branch_pile=dict(label="枯枝堆", kind="pile"),
)

# ================================================================ 基础几何

def ring_tube(pts, radii, sides, jitter, rng, grooves=0, groove_amp=0.13):
    """多段圆管：每环独立半径 + 径向抖动 + 纵向树皮沟槽。

    grooves>0 时按角度锯齿向"只削不鼓"地收半径（3~5 条纵沟沿轴贯通），
    10m 内能读出树皮的纵向开裂，而不是一根光滑圆柱。
    只削不鼓 → 描边反壳（外扩固定宽度）不会与皮面交叠。
    返回 (verts, faces, shade)：shade 是每顶点的沟槽明暗（1=皮面，<1=沟底），
    交给顶点色压暗，沟槽才有"暗缝"的深度。
    """
    verts, faces, shade = [], [], []
    n = len(pts)
    gph = rng.uniform(0.0, 6.283) if grooves else 0.0
    for i, pt in enumerate(pts):
        for j in range(sides):
            a = 2.0 * math.pi * j / sides
            g = 1.0
            if grooves:
                g = 1.0 - groove_amp * max(
                    0.0, math.sin(grooves * a + gph)) ** 1.4
            rr = radii[i] * g * (1.0 + rng.uniform(-jitter, jitter))
            verts.append((pt[0] + math.cos(a) * rr,
                          pt[1] + math.sin(a) * rr, pt[2]))
            shade.append(0.55 + 0.45 * g)
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
    return verts, faces, shade


def moss_vcols(rng, verts, faces, up_thresh=0.30, amt=1.0, tint=0.85):
    """按顶点法线的「朝上程度」上苔藓色（顶点色，不新增几何）。

    逐面算世界法线 → 累加到顶点 → nz>阈值才混苔色，边界用 fBm 打散
    （苔藓不是一圈整齐的绿环，而是上表面成片、侧面零星、底面没有）。
    返回 bark 材质的顶点色倍率；配合 _add_vcol_mul 生效。
    """
    n = len(verts)
    acc = [[0.0, 0.0, 0.0] for _ in range(n)]
    for f in faces:
        if len(f) < 3:
            continue
        a, b, c = verts[f[0]], verts[f[1]], verts[f[2]]
        u = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
        w = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
        nx = u[1] * w[2] - u[2] * w[1]
        ny = u[2] * w[0] - u[0] * w[2]
        nz = u[0] * w[1] - u[1] * w[0]
        for i in f:
            acc[i][0] += nx
            acc[i][1] += ny
            acc[i][2] += nz
    # 绕序可能整体朝内：按多数派自动翻符号
    pos = sum(1 for ax, ay, az in acc if az > up_thresh)
    neg = sum(1 for ax, ay, az in acc if az < -up_thresh)
    sgn = -1.0 if neg > pos * 3 else 1.0
    off = (rng.uniform(0.0, 64.0), rng.uniform(0.0, 64.0),
           rng.uniform(0.0, 64.0))
    out = []
    for i, v in enumerate(verts):
        ax, ay, az = acc[i]
        ln = math.sqrt(ax * ax + ay * ay + az * az) or 1.0
        nz = az / ln * sgn
        n1 = gg.noise.noise_vector(
            (v[0] * 5.0 + off[0], v[1] * 5.0 + off[1],
             v[2] * 5.0 + off[2])).x
        t = max(0.0, (nz - up_thresh) / (1.0 - up_thresh))
        t = min(1.0, t * (1.0 + 0.75 * n1)) * amt
        # 苔色：压红/蓝、抬绿 → 棕皮上呈暗苔绿
        out.append((1.0 - 0.42 * t * tint, 1.0 - 0.06 * t * tint,
                    1.0 - 0.58 * t * tint, 1.0))
    return out


def jag_endcap(z_end, r_end, sides, rng, top):
    """撕裂断口端盖（三环：皮边 → 参差木纤维环 → 深凹芯）。

    top=True 端面朝 +z。相比旧的"一环 + 中心"锥面（正面看就是一块平饼），
    这里做成有台阶的断口：
      ① 外环 r≈0.97 齐皮边；
      ② 中环 r 0.52~0.80、沿轴内凹 0.10~0.30r（参差 → 木纤维撕断的尖齿）；
      ③ 芯盘 r≈0.34、再内凹 0.45~0.75r（干缩断芯的黑洞）。
    正面/斜面都能读出"被撅断"而不是"被锯平"，三角约 4·sides。
    """
    verts, faces = [], []
    sgn = 1 if top else -1
    notch = rng.uniform(0.0, 6.283)
    z0 = z_end
    # ① 外环（贴皮，轻微参差）
    for j in range(sides):
        a = 2.0 * math.pi * j / sides
        rr = r_end * rng.uniform(0.94, 1.00)
        verts.append((math.cos(a) * rr, math.sin(a) * rr,
                      z0 - sgn * rng.uniform(0.0, 0.04) * r_end))
    # ② 中环（内凹 + 半径参差 → 撕裂齿）
    m0 = len(verts)
    for j in range(sides):
        a = 2.0 * math.pi * j / sides + rng.uniform(-0.10, 0.10)
        rr = r_end * rng.uniform(0.52, 0.80)
        cut = (0.10 + 0.20 * (0.5 + 0.5 * math.sin(a * 3.0 + notch)))
        verts.append((math.cos(a) * rr, math.sin(a) * rr,
                      z0 - sgn * cut * r_end))
    # ③ 芯盘（更深的内凹）
    i0 = len(verts)
    dip = r_end * rng.uniform(0.45, 0.75)
    for j in range(sides):
        a = 2.0 * math.pi * j / sides
        rr = r_end * rng.uniform(0.26, 0.40)
        verts.append((math.cos(a) * rr, math.sin(a) * rr, z0 - sgn * dip))
    for j in range(sides):
        j2 = (j + 1) % sides
        # 皮边 → 木环
        faces.append((j, j2, m0 + j2, m0 + j))
        # 木环 → 芯盘
        faces.append((m0 + j, m0 + j2, i0 + j2, i0 + j))
    ci = len(verts)
    verts.append((rng.uniform(-0.2, 0.2) * r_end,
                  rng.uniform(-0.2, 0.2) * r_end, z0 - sgn * dip * 1.05))
    for j in range(sides):
        j2 = (j + 1) % sides
        faces.append((ci, i0 + j, i0 + j2) if top else (ci, i0 + j2, i0 + j))
    if not top:                       # 底面朝 -z：整体翻绕序
        faces = [tuple(reversed(f)) for f in faces]
    return verts, faces


def _log_radii(rng, r0, n):
    """倒木半径剖面：向梢部收细 + 正弦鼓胀 + 根部外张。"""
    ph = rng.uniform(0, 6.283)
    return [max(0.02,
                r0 * (1.0 - 0.32 * i / (n - 1))
                * (1.0 + 0.10 * math.sin(i / (n - 1) * 9.0 + ph))
                * (1.0 + 0.28 * math.exp(-6.0 * i / (n - 1))))
            for i in range(n)]


def _l2w(pt, tl, a2, off, dz):
    """局部点 → 变换 → 偏移 → 全局贴地下移。"""
    w = gg.transform_points([pt], tl, a2)[0]
    return (w[0] + off[0], w[1] + off[1], w[2] + off[2] + dz)


# ================================================================ 倒木

def add_log(rng, mats, mesh, p, broken=False, moss_p=0.0, moss_n=(4, 7)):
    """倒木：横放枯干（沿 +z 建再倒平），两端断口盖；可选中段断裂与苔斑。"""
    L = rng.uniform(*p["log_len"])
    r0 = rng.uniform(*p["log_r"])
    seg, sides = p["seg"], p["sides"]
    n = seg + 1
    droop = rng.uniform(0.18, 0.32)       # 梢端下垂量（落地感）
    zs_all = [-L / 2 + L * i / seg - droop * (i / seg) ** 2
              for i in range(n)]
    rs_all = _log_radii(rng, r0, n)
    tilt = rng.uniform(1.44, 1.56)
    az = rng.uniform(0.0, 6.283)
    # 预览相机固定在 20° 方位（视线方位 200°）：轴向避免与视线平行，
    # 否则端面正对镜头。命中时转 90° 保证侧面示人。
    if abs(math.sin(az - math.radians(200.0))) < 0.55:
        az += math.radians(90.0)

    segs = []
    if broken:
        k = int(n * rng.uniform(0.40, 0.50))
        gap = rng.uniform(0.04, 0.10)
        segs.append((zs_all[:k], rs_all[:k], tilt, az, (0.0, 0.0, 0.0)))
        segs.append(([z + gap for z in zs_all[k:]],
                     [r * rng.uniform(0.85, 0.95) for r in rs_all[k:]],
                     tilt + rng.uniform(-0.06, 0.10),
                     az + rng.uniform(-0.30, 0.30),
                     (rng.uniform(-0.05, 0.05), rng.uniform(-0.05, 0.05),
                      0.0)))
    else:
        segs.append((zs_all, rs_all, tilt, az, (0.0, 0.0, 0.0)))

    # 先建局部几何 → 变换到世界 → 按全局最低点贴地（埋 0.02）
    pieces = []       # (mat_key, verts, faces, seg_idx)
    shades = {}       # seg_idx → 每顶点沟槽明暗
    for si, (zs, rs, tl, a2, off) in enumerate(segs):
        tube_v, tube_f, tube_sh = ring_tube([(0, 0, z) for z in zs], rs, sides,
                                            p["bark_jitter"], rng,
                                            grooves=p["bark_grooves"],
                                            groove_amp=p["bark_groove_amp"])
        last = len(tube_v) - sides
        cap_t = jag_endcap(zs[-1], rs[-1], sides, rng, top=True)
        cap_b = jag_endcap(zs[0], rs[0], sides, rng, top=False)
        pieces.append(("bark", tube_v, tube_f, si))
        shades[si] = tube_sh
        pieces.append(("wood", *cap_t, si))
        pieces.append(("wood", *cap_b, si))
    for pi, (key, verts, faces, si) in enumerate(pieces):
        zs, rs, tl, a2, off = segs[si]
        pieces[pi] = (key, [_l2w(v, tl, a2, off, 0.0) for v in verts],
                      faces, si)
    # 分段贴地：每段独立落到地面（断木第二段远端着地，断口保持离地悬空），
    # 每段的下移量同步折进 segs 的 off，保证后续断枝桩 / 苔斑锚点一致
    seg_minz = {}
    for key, verts, faces, si in pieces:
        seg_minz[si] = min(seg_minz.get(si, 1e9),
                           min(v[2] for v in verts))
    base_z = min(seg_minz.values())
    for si in seg_minz:
        zs, rs, tl, a2, off = segs[si]
        segs[si] = (zs, rs, tl, a2,
                    (off[0], off[1], off[2] + base_z - seg_minz[si]))
    for pi, (key, verts, faces, si) in enumerate(pieces):
        d = base_z - seg_minz[si]
        pieces[pi] = (key, [(v[0], v[1], v[2] + d) for v in verts],
                      faces, si)
    minz = min(v[2] for _, vs, _, _ in pieces for v in vs)
    dz = -minz - 0.02
    for key, verts, faces, si in pieces:
        verts = [(v[0], v[1], v[2] + dz) for v in verts]
        cols = None
        if key == "bark":
            # 苔藓只长在朝上的面：顶点色按世界法线 nz 混苔绿；
            # 再乘纵沟明暗（shade）→ 沟槽有暗缝，不是光滑圆柱
            cols = moss_vcols(rng, verts, faces,
                              amt=min(1.0, 0.45 + 0.55 * moss_p))
            sh = shades.get(si)
            if sh and len(sh) == len(cols):
                cols = [(c[0] * s, c[1] * s, c[2] * s, 1.0)
                        for c, s in zip(cols, sh)]
        mesh.add(mats[key], verts, faces, colors=cols)

    # 断枝桩：粗壮短枝从干身斜出（饥荒倒木的节疤感）
    for si, (zs, rs, tl, a2, off) in enumerate(segs):
        for _ in range(rng.randint(2, 3)):
            t = rng.uniform(0.3, 0.7)
            zt = zs[0] + (zs[-1] - zs[0]) * t
            aw = rng.uniform(0.0, 6.283)
            start = _l2w((math.cos(aw) * rs[int(t * (len(zs) - 1))] * 0.8,
                          math.sin(aw) * rs[int(t * (len(zs) - 1))] * 0.8, zt),
                         tl, a2, off, dz)
            l = rng.uniform(0.18, 0.34)
            mid = (start[0] + math.cos(aw) * l * 0.5,
                   start[1] + math.sin(aw) * l * 0.5,
                   start[2] + rng.uniform(0.0, 0.10))
            end = (start[0] + math.cos(aw) * l,
                   start[1] + math.sin(aw) * l,
                   start[2] + rng.uniform(-0.06, 0.14))
            mesh.add(mats["twig"], *gs.stem_geo([start, mid, end],
                                                0.024, 0.006, sides=4))

    # 苔斑：压扁低模球贴在「世界顶面」（轴点 + 世界 up），嵌入木面
    if rng.random() < moss_p:
        for _ in range(rng.randint(*moss_n)):
            si = rng.randrange(len(segs))
            zs, rs, tl, a2, off = segs[si]
            t = rng.uniform(0.15, 0.85)
            idx = min(int(t * (len(zs) - 1)), len(zs) - 1)
            axis_pt = _l2w((0, 0, zs[idx]), tl, a2, off, dz)
            s = rng.uniform(0.12, 0.21)
            # 中心抬到圆柱正表面附近（嵌 30%），压扁球顶露出木面
            mesh.add(mats["moss"], *gg.sphere_geo(lat=3, lon=6),
                     loc=(axis_pt[0] + rng.uniform(-0.04, 0.04),
                          axis_pt[1] + rng.uniform(-0.04, 0.04),
                          axis_pt[2] + rs[idx] - s * 0.30),
                     scale=(s, s * rng.uniform(0.75, 1.0), s * 0.45))


# ================================================================ 树桩

def add_stump(rng, mats, mesh, p):
    """树桩：直立短桩 + 木色锯齿断口顶 + 内芯盘 + 外张根 + 顶缘苔藓。"""
    H = rng.uniform(*p["stump_h"])
    r0 = rng.uniform(*p["stump_r"])
    sides, n = 10, 6
    ph = rng.uniform(0, 6.283)
    zs = [-0.08 + (H + 0.08) * i / (n - 1) for i in range(n)]
    rs = []
    for i in range(n):
        t = i / (n - 1)
        rr = (r0 * (1.0 - 0.18 * t)
              * (1.0 + 0.30 * math.exp(-t * 7.0))          # 根部外张
              * (1.0 + 0.07 * math.sin(t * 7.0 + ph)))
        rs.append(max(rr, 0.03))
    verts, faces, shade = ring_tube([(0, 0, z) for z in zs], rs, sides,
                                    p["bark_jitter"], rng,
                                    grooves=3, groove_amp=p["bark_groove_amp"])
    # 顶部 7cm 混苔色（顶点色按高度收边，断口木芯保持亮木色）+ 纵沟明暗
    cols = []
    for k, v in enumerate(verts):
        t = max(0.0, (v[2] - (H - 0.07)) / 0.07) * 0.85
        t = min(1.0, t)
        s = shade[k]
        cols.append(((1.0 - 0.40 * t) * s, (1.0 - 0.06 * t) * s,
                     (1.0 - 0.55 * t) * s, 1.0))
    mesh.add(mats["bark"], verts, faces, colors=cols)
    mesh.add(mats["wood"], *jag_endcap(H, rs[-1], sides, rng, top=True))
    # 内芯：略下沉的扁圆盘（锯齿断口中央的年轮芯）
    mesh.add(mats["wood"], *gg.sphere_geo(lat=2, lon=7),
             loc=(0, 0, H - 0.02),
             scale=(rs[-1] * 0.70, rs[-1] * 0.70, 0.022))
    # 外张根：粗壮匍匐锥根从桩身扎地
    for _ in range(rng.randint(5, 7)):
        a = rng.uniform(0.0, 6.283)
        l = rng.uniform(0.30, 0.52)
        p0 = (math.cos(a) * r0 * 0.55, math.sin(a) * r0 * 0.55,
              rng.uniform(0.03, 0.10))
        p1 = (math.cos(a) * (r0 + l * 0.7), math.sin(a) * (r0 + l * 0.7),
              -0.02)
        p2 = (math.cos(a) * (r0 + l), math.sin(a) * (r0 + l), -0.06)
        mesh.add(mats["bark"], *gs.stem_geo([p0, p1, p2],
                                            0.062, 0.014, sides=4))
    # 顶缘苔藓：只挂外缘小簇，露出中央锯齿断口
    for _ in range(rng.randint(2, 3)):
        a = rng.uniform(0.0, 6.283)
        s = rng.uniform(0.06, 0.10)
        mesh.add(mats["moss"], *gg.sphere_geo(lat=3, lon=6),
                 loc=(math.cos(a) * rs[-1] * 0.88, math.sin(a) * rs[-1] * 0.88,
                      H - 0.005),
                 scale=(s, s * 0.8, s * 0.35))


# ================================================================ 枯枝堆

def add_pile(rng, mats, mesh, p):
    """枯枝堆：弯弓折断的粗枝（中段拱起落地）+ 散布交叉的短细枝 + 苔斑。"""
    # 粗枝：折断大枝的弯弓（两端落地、中段拱起，枝短堆紧）
    for _ in range(rng.randint(3, 4)):
        a = rng.uniform(0.0, 6.283)
        l = rng.uniform(0.55, 0.95)
        arch = rng.uniform(0.10, 0.18)
        wob = rng.uniform(-0.5, 0.5)
        tilt = rng.uniform(1.25, 1.40)
        pts = []
        for k in range(5):
            t = k / 4
            aa = a + wob * t
            pts.append((math.sin(tilt) * math.cos(aa) * l * t,
                        math.sin(tilt) * math.sin(aa) * l * t,
                        math.sin(math.pi * t) * arch - 0.02))
        r = rng.uniform(0.028, 0.045)
        # 粗枝也带树皮纵沟 + 上表面苔色（与倒木同一套几何语言）
        bv, bf, bsh = ring_tube([pts[0]] + pts + [pts[-1]],
                                [r * 0.85] + [r * (1.0 - 0.15 * k / 4)
                                              for k in range(5)] + [r * 0.55],
                                6, p["bark_jitter"], rng,
                                grooves=3, groove_amp=p["bark_groove_amp"])
        mc = moss_vcols(rng, bv, bf, amt=0.55)
        mesh.add(mats["twig"], bv, bf,
                 colors=[(c[0] * s, c[1] * s, c[2] * s, 1.0)
                         for c, s in zip(mc, bsh)])
    # 细枝：短、散布起止、随机交叉（不再从心放射）
    for _ in range(rng.randint(12, 16)):
        d0x = rng.uniform(-0.24, 0.24)
        d0y = rng.uniform(-0.24, 0.24)
        z0 = rng.uniform(0.0, 0.12)
        l = rng.uniform(0.30, 0.80)
        tilt = rng.uniform(0.90, 1.45)
        aa = rng.uniform(0.0, 6.283)
        rr = rng.uniform(0.010, 0.020)
        pts = []
        for k in range(4):
            t = k / 3
            pts.append((d0x + math.sin(tilt) * math.cos(aa) * l * t,
                        d0y + math.sin(tilt) * math.sin(aa) * l * t,
                        z0 + math.cos(tilt) * l * t * rng.uniform(0.2, 0.6)
                        + 0.02))
        mesh.add(mats["twig"], *gs.stem_geo(pts, rr, rr * 0.35, sides=4))
    # 苔斑：堆隙贴地小点缀
    for _ in range(rng.randint(2, 4)):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.0, 0.4)
        s = rng.uniform(0.07, 0.12)
        mesh.add(mats["moss"], *gg.sphere_geo(lat=3, lon=6),
                 loc=(math.cos(a) * d, math.sin(a) * d, -0.01),
                 scale=(s, s * 0.8, s * 0.35))


# ================================================================ 材质

def build_materials():
    """枯木专用材质：深枯皮 / 亮木芯 / 苔绿 / 细枝（走 make_mat 统一增益漏斗）。"""
    mats = gg.build_materials(gg.VARIANTS["verdant"])   # 借 outline 材质
    mats["bark"] = gg.make_mat("GC_BarkD", (0.20, 0.14, 0.09), 0.95)
    mats["wood"] = gg.make_mat("GC_Wood", (0.52, 0.40, 0.24), 0.90)
    mats["moss"] = gg.make_mat("GC_Moss", (0.27, 0.35, 0.15), 0.88)
    mats["twig"] = gg.make_mat("GC_Twig", (0.33, 0.23, 0.13), 0.92)
    for k in ("bark", "wood", "moss", "twig"):
        gg._add_vcol_mul(mats[k])       # 顶点色（苔藓分界 / 树皮明暗）生效
    return mats


# ================================================================ 主流程

def build_deadwood(seed, variant_key, render_path=None, export_path=None):
    cfg = VARIANTS[variant_key]
    p = copy.deepcopy(BASE_PARAMS)

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[game_deadwood] variant={variant_key}({cfg['label']}) seed={seed}")

    gg.clear_scene()
    mats = build_materials()
    mesh = gg.MeshBatch()

    if cfg["kind"] == "log":
        add_log(rng, mats, mesh, p,
                broken=cfg.get("broken", False),
                moss_p=cfg.get("moss_p", 0.0),
                moss_n=cfg.get("moss_n", p["moss_n"]))
    elif cfg["kind"] == "stump":
        add_stump(rng, mats, mesh, p)
    else:
        add_pile(rng, mats, mesh, p)

    # 反壳描边：按材质分发（make_mat 按名复用 → 名字恒定可靠）
    for obj in mesh.flush():
        name = obj.data.materials[0].name if obj.data.materials else ""
        if name in ("GC_BarkD",):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_wood"])
        elif name in ("GC_Wood",):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_cap"])
        elif name in ("GC_Twig",):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_twig"])
        elif name in ("GC_Moss",):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_moss"])

    # 量尺寸
    maxz = 0.0
    n_vert = 0
    minx = miny = 1e9
    maxx = maxy = -1e9
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or "GC_Ground" in obj.name:
            continue
        n_vert += len(obj.data.vertices)
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x); maxx = max(maxx, co.x)
            miny = min(miny, co.y); maxy = max(maxy, co.y)
            maxz = max(maxz, co.z)
    span = max(maxx - minx, maxy - miny)
    print(f"[game_deadwood] verts={n_vert} size: h={maxz:.2f}m span={span:.2f}m")

    if render_path:
        gg.add_ground(mats, mesh, max(span * 0.9, 1.0) + 2.0)
        ground_objs = [o for o in mesh.flush() if "GC_Ground" in o.name]
        gg.setup_camera_lights(maxz, span)
        sun = bpy.data.objects.get("GC_Sun")
        if sun:
            sun.data.energy = 2.8
        fill = bpy.data.objects.get("GC_Fill")
        if fill:
            fill.data.energy = 0.9
        sc = bpy.context.scene
        try:
            sc.view_settings.look = "AgX - Medium High Contrast"
        except Exception:
            pass
        sc.view_settings.exposure = -0.2
        gg.render_preview(render_path, res=(720, 540))
        print(f"[game_deadwood] rendered {render_path}")
        for obj in ground_objs:
            bpy.data.objects.remove(obj, do_unlink=True)

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "GC_Ground" in obj.name:
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)),
                    exist_ok=True)
        gg.flatten_vcol_for_export()
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[game_deadwood] exported {export_path}")

    print(f"[game_deadwood] done in {time.time() - t0:.1f}s")
    return dict(variant=variant_key, seed=seed, h=round(maxz, 2),
                span=round(span, 2), verts=n_vert)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed = 1
    variant = None
    do_all = False
    render_path = None
    export_path = None
    outdir = None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--all":
            do_all = True
            i += 1
        elif arg == "--variant" and i + 1 < len(argv):
            variant = argv[i + 1]
            if variant not in VARIANTS:
                print(f"[game_deadwood] unknown --variant {variant!r}; "
                      f"legal variants = {sorted(VARIANTS)}", file=sys.stderr)
                raise SystemExit(64)
            i += 2
        elif arg == "--render" and i + 1 < len(argv):
            render_path = argv[i + 1]
            i += 2
        elif arg == "--export" and i + 1 < len(argv):
            export_path = argv[i + 1]
            i += 2
        elif arg == "--outdir" and i + 1 < len(argv):
            outdir = argv[i + 1]
            i += 2
        elif arg == "--seed" and i + 1 < len(argv):
            seed = int(argv[i + 1])
            i += 2
        else:
            seed = int(arg)
            i += 1

    script_dir = os.path.dirname(os.path.abspath(__file__))
    if outdir is None:
        outdir = os.path.normpath(os.path.join(script_dir, "..", "previews"))

    if do_all:
        keys = list(VARIANTS.keys())
        if variant and variant in VARIANTS:
            keys = [variant]
        results = []
        for k, key in enumerate(keys):
            results.append(build_deadwood(
                seed + k * 101, key,
                render_path=os.path.join(outdir, f"deadwood_{key}.png")))
        print("\n[game_deadwood] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<6} "
                  f"seed={r['seed']:<5} h={r['h']}m span={r['span']}m "
                  f"verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "log"
        build_deadwood(seed, variant, render_path=render_path,
                       export_path=export_path)


if __name__ == "__main__":
    main()
