# -*- coding: utf-8 -*-
"""矿区矿渣 / 高原砾石覆盖件生成器（2026-12-14 石材优化轮补源）。

背景
----
`cover_scree.gd` / `cover_gravel.gd` 的注释都写着「与生成器 make_cover_scree.py /
make_cover_gravel.py 同源」，但仓库里这两个脚本**并不存在**（只有导出的 .glb）。
这一轮要优化石材，`assets/quad` 下的 qt_cover_scree_* / qt_cover_gravel_* 又是
「碎石坡 / 碎砾」的一部分，所以按两份 GD 里已经写死的外部契约把源补回来：

  · 尺寸/面数/色板/碎屑密度都以 GD 常量为准，不自己发明（GD 是这几件的真相源）；
  · 顶点色用 GD 的 PALETTE 线性值，不改色；
  · 导出路径、材质名（qt_cover_*_mat）与旧件一致；
  · 摆位规则（无底盘碎屑簇 / 压实床）按 GD 注释的形态描述实现。

用法
----
  blender --background --factory-startup --python make_cover_stone.py -- \
      --export <assets/quad> [--preview <dir>] [--only a,b]

纯四边形（每块渣都是顶面 + 侧壁 + 底面的棱柱），平直着色，单材质。
"""
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
QUAD_LIB = os.path.abspath(os.path.join(HERE, "..", "..", "quad-procedural", "scripts"))
if QUAD_LIB not in sys.path:
    sys.path.insert(0, QUAD_LIB)

import bpy  # noqa: E402
import quad_lib as Q  # noqa: E402


def arg(name, default=""):
    a = sys.argv
    if "--" in a:
        a = a[a.index("--") + 1:]
    if name in a:
        i = a.index(name)
        if i + 1 < len(a):
            return a[i + 1]
        return "1"
    return default


EXPORT_DIR = arg("--export", "/tmp/cover_stone")
PREVIEW_DIR = arg("--preview", "")
ONLY = [s for s in arg("--only", "").split(",") if s]


# ──────────────────────────────────────────────────────────────
# 色板：直接抄 cover_scree.gd / cover_gravel.gd 的 PALETTE（线性）
# ──────────────────────────────────────────────────────────────
SCREE = {
    "rust_a": (0.300, 0.132, 0.055),
    "rust_b": (0.192, 0.082, 0.038),
    "iron": (0.118, 0.100, 0.086),
    "coal": (0.048, 0.047, 0.045),
    "fines": (0.056, 0.043, 0.030),
    "stain": (0.195, 0.100, 0.050),
    "soil": (0.155, 0.118, 0.080),
    "soil_dk": (0.085, 0.062, 0.042),
}
GRAVEL = {
    "crevice": (0.058, 0.050, 0.042),
    "mid": (0.205, 0.196, 0.180),
    "light": (0.292, 0.278, 0.252),
    "dark": (0.128, 0.122, 0.112),
    "warm": (0.238, 0.205, 0.162),
}


def sh(c, k):
    return tuple(min(1.0, v * k) for v in c)


def _pick(rng, pairs):
    """按权重取色：pairs = ((权重, 颜色), ...)。"""
    r = rng.random() * sum(w for w, _ in pairs)
    for w, c in pairs:
        r -= w
        if r <= 0:
            return c
    return pairs[-1][1]


def _cap(b, ring_pts, y, col, up=True):
    """多边形封口（全四边形）：中心扇形，每片覆盖 2 个扇区。

    4 棱 → 2 片；5 棱 → 2 片（0-1-2 / 2-3-4）。绝不产出三角面。
    """
    n = len(ring_pts)
    c = b.v(sum(b.pos[i][0] for i in ring_pts) / n, y,
            sum(-b.pos[i][1] for i in ring_pts) / n)
    if n % 2 == 0:
        for i in range(0, n, 2):
            a, bb, cc = ring_pts[i], ring_pts[(i + 1) % n], ring_pts[(i + 2) % n]
            if up:
                b.quad(c, a, bb, cc, col)
            else:
                b.quad(c, cc, bb, a, col)
    else:
        if up:
            b.quad(c, ring_pts[0], ring_pts[1], ring_pts[2], col)
            b.quad(c, ring_pts[2], ring_pts[3], ring_pts[4], col)
        else:
            b.quad(c, ring_pts[2], ring_pts[1], ring_pts[0], col)
            b.quad(c, ring_pts[4], ring_pts[3], ring_pts[2], col)


def _chip(b, x, z, r, h, yaw, rng, col, sides=4, jag=0.18, tilt=0.0):
    """一块渣：顶面 + 侧壁 + 底面（= sides+4 个四边形，12~14 tri）。

    侧面按朝向取 0.76~1.08 的明度（与 GD 的「侧面渐变」一致），顶面 ×1.10，
    底环 ×0.68。底面必须有：碎屑压地 1~2 cm，从坡下往上看不能漏空。
    """
    step = math.tau / sides
    cs, sn = math.cos(yaw), math.sin(yaw)
    lo, hi = [], []
    for i in range(sides):
        a = i * step
        rr = r * (1.0 + rng.uniform(-jag, jag))
        lx, lz = math.cos(a) * rr, math.sin(a) * rr * 0.92
        # tilt：顶面整体向 tilt 方向歪，避免所有渣都是水平顶
        dy = math.cos(a - tilt) * r * 0.30
        lo.append(b.v(x + cs * lx - sn * lz, 0.0, z + sn * lx + cs * lz))
        hi.append(b.v(x + cs * lx - sn * lz, h + dy, z + sn * lx + cs * lz))
    for i in range(sides):
        j = (i + 1) % sides
        a = (i + 0.5) * step
        lit = 0.76 + 0.32 * (0.5 + 0.5 * math.cos(a - tilt))
        b.quad(lo[i], hi[i], hi[j], lo[j], sh(col, lit))
    _cap(b, hi, h, sh(col, 1.10), up=True)
    _cap(b, lo, 0.0, sh(col, 0.68), up=False)


def _fit(b, xr=None, yr=None, zr=None):
    xs = [p[0] for p in b.pos]
    zs = [-p[1] for p in b.pos]
    ys = [p[2] for p in b.pos]

    def axis(vals, tgt):
        if tgt is None:
            return lambda v: v
        lo, hi = min(vals), max(vals)
        k = (tgt[1] - tgt[0]) / ((hi - lo) or 1.0)
        return lambda v: tgt[0] + (v - lo) * k

    fx, fy, fz = axis(xs, xr), axis(ys, yr), axis(zs, zr)
    b.pos = [(fx(p[0]), -fz(-p[1]), fy(p[2])) for p in b.pos]
    return b


# ══════════════════════════════════════════════════════════════
# 矿区矿渣
# ══════════════════════════════════════════════════════════════
def _scree_color(rng, small=False):
    if small and rng.random() < 0.16:
        return SCREE["fines"]
    return _pick(rng, ((0.45, SCREE["rust_a"]), (0.25, SCREE["rust_b"]),
                       (0.20, SCREE["iron"]), (0.10, SCREE["coal"])))


def build_scree_bed(seed, big=6, mid=52, tiny=26, extent=1.098):
    """矿渣碎屑簇：无底盘，向日葵螺旋落位，密度向外羽化（2.5 × 2.5 m）。"""
    rng = random.Random(seed)
    b = Q.QB()
    n = big + mid + tiny
    golden = math.pi * (3.0 - math.sqrt(5.0))
    for i in range(n):
        # 向日葵螺旋：r 按 sqrt 增长，密度均匀；再乘 1.06 让最外圈略微溢出
        rn = math.sqrt((i + 0.5) / n) * 1.18
        a = i * golden + rng.uniform(-0.16, 0.16)
        x = math.cos(a) * rn * rng.uniform(0.96, 1.04)
        z = math.sin(a) * rn * rng.uniform(0.96, 1.04)
        if i < big:
            r = rng.uniform(0.105, 0.155)          # 21~31 cm（投影面积换密度）
            h = rng.uniform(0.070, 0.105)
            sides = 5 if i % 2 else 4
        elif i < big + mid:
            r = rng.uniform(0.055, 0.100)          # 11~20 cm
            h = rng.uniform(0.045, 0.080)
            sides = 4 if rng.random() < 0.85 else 5
        else:
            r = rng.uniform(0.028, 0.052)          # 5.6~10 cm
            h = rng.uniform(0.020, 0.045)
            sides = 4
        col = _scree_color(rng, small=(i >= big + mid))
        _chip(b, x, z, r, h, rng.uniform(0.0, math.tau), rng, col, sides=sides,
              jag=0.24, tilt=rng.uniform(0.0, math.tau))
    # 整体压地：底面沉到 -0.045（GD 的 BED_SINK 1 cm + 大块渣埋深）
    _fit(b, xr=(-extent, extent), yr=(-0.045, 0.105), zr=(-1.250, 1.250))
    return b, f"qt_cover_scree_bed_{ 'a' if seed % 2 else 'b' }"


def build_scree_shard(seed=901):
    """渣屑簇：1.16 × 1.16 m，补在簇间与坡脚。"""
    rng = random.Random(seed)
    b = Q.QB()
    for i in range(10):
        rn = math.sqrt((i + 0.5) / 10.0) * 0.56
        a = i * math.pi * (3.0 - math.sqrt(5.0)) + rng.uniform(-0.2, 0.2)
        r = rng.uniform(0.020, 0.055)
        _chip(b, math.cos(a) * rn, math.sin(a) * rn, r,
              rng.uniform(0.020, 0.050), rng.uniform(0.0, math.tau), rng,
              _scree_color(rng), sides=4 if rng.random() < 0.8 else 5, jag=0.26,
              tilt=rng.uniform(0.0, math.tau))
    _fit(b, xr=(-0.580, 0.580), yr=(-0.070, 0.090), zr=(-0.580, 0.580))
    return b, "qt_cover_scree_shard"


def build_scree_chunk(seed=911):
    """大块矿渣 / 煤矸：0.80 × 0.72 m，近景识别件（5 棱、两块叠咬）。"""
    rng = random.Random(seed)
    b = Q.QB()
    _chip(b, -0.05, 0.02, 0.30, 0.28, 0.4, rng, SCREE["rust_b"], sides=5,
          jag=0.20, tilt=2.1)
    _chip(b, 0.16, -0.10, 0.16, 0.20, 1.1, rng, SCREE["rust_a"], sides=4,
          jag=0.22, tilt=4.0)
    _chip(b, -0.20, -0.14, 0.12, 0.15, 2.4, rng, SCREE["iron"], sides=4,
          jag=0.24, tilt=1.0)
    _fit(b, xr=(-0.400, 0.400), yr=(-0.075, 0.200), zr=(-0.360, 0.360))
    return b, "qt_cover_scree_chunk"


# ══════════════════════════════════════════════════════════════
# 高原砾石
# ══════════════════════════════════════════════════════════════
def build_gravel_bed(seed, cells=11, extra=12):
    """压实砾石床：暗缝底盘 + 抖动格点细砾面 + 混级石 + 边缘石（2.36 × 2.36 m）。"""
    rng = random.Random(seed)
    b = Q.QB()
    half = 1.18
    # 底盘：八边形（披萨扇形 4 片 = 8 tri），色 = 砾石缝暗底
    ring = []
    for i in range(8):
        a = math.tau * i / 8 + math.pi / 8
        rr = half * 0.985
        ring.append(b.v(math.cos(a) * rr, 0.0, math.sin(a) * rr))
    c = b.v(0.0, 0.0, 0.0)
    for i in range(0, 8, 2):
        b.quad(c, ring[i], ring[(i + 1) % 8], ring[(i + 2) % 8], GRAVEL["crevice"])
    # 格点细砾面：每格一个四边形，±1 cm 高差，颜色四选一
    cell_cols = (GRAVEL["mid"], GRAVEL["light"], GRAVEL["dark"], GRAVEL["warm"])
    step = 2.0 * half * 0.94 / cells
    for gy in range(cells):
        for gx in range(cells):
            cx = -half * 0.94 + (gx + 0.5) * step
            cz = -half * 0.94 + (gy + 0.5) * step
            # 椭圆掩膜 → 边缘不规则，床与床之间留缝
            if (cx / (half * 0.80)) ** 2 + (cz / (half * 0.80)) ** 2 > 1.0:
                continue
            if rng.random() < 0.10:
                continue
            jx = rng.uniform(-0.30, 0.30) * step
            jz = rng.uniform(-0.30, 0.30) * step
            # 格胞略微交叠（0.53~0.60 步长）：缝宽 1~2 cm 才是「压实的砾石面」，
            # 0.44~0.50 那条缝有 4~5 cm，俯视读成瓷砖地面
            hw = step * rng.uniform(0.53, 0.60)
            hd = step * rng.uniform(0.53, 0.60)
            y = rng.uniform(0.010, 0.022)
            col = cell_cols[rng.randrange(4)]
            v = [b.v(cx + jx - hw, y, cz + jz - hd),
                 b.v(cx + jx - hw, y, cz + jz + hd),
                 b.v(cx + jx + hw, y, cz + jz + hd),
                 b.v(cx + jx + hw, y, cz + jz - hd)]
            b.quad(v[0], v[1], v[2], v[3], sh(col, 1.08))
    # 混级石 8 颗 + 边缘石 10~14 颗：顶面只露 3~7 cm
    stones = [(rng.uniform(-0.82, 0.82) * half, rng.uniform(-0.82, 0.82) * half,
               rng.uniform(0.10, 0.24), rng.uniform(0.05, 0.09)) for _ in range(8)]
    for i in range(extra):
        a = i / extra * math.tau + rng.uniform(-0.12, 0.12)
        stones.append((math.cos(a) * half * rng.uniform(0.86, 0.98),
                       math.sin(a) * half * rng.uniform(0.86, 0.98),
                       rng.uniform(0.07, 0.16), rng.uniform(0.035, 0.07)))
    for i, (x, z, r, h) in enumerate(stones):
        col = cell_cols[(i + 1) % 4] if i % 2 else GRAVEL["warm"]
        _chip(b, x, z, r, h, rng.uniform(0.0, math.tau), rng, col,
              sides=4 if rng.random() < 0.75 else 5, jag=0.26,
              tilt=rng.uniform(0.0, math.tau))
    _fit(b, xr=(-1.180, 1.180), yr=(-0.080, 0.090), zr=(-1.180, 1.180))
    return b, f"qt_cover_gravel_bed_{ 'a' if seed % 2 else 'b' }"


def build_gravel_scatter(seed=921):
    """小簇 1.24 × 1.24 m：打散 2.36 m 的网格重复感。"""
    rng = random.Random(seed)
    b = Q.QB()
    for i in range(10):
        rn = math.sqrt((i + 0.5) / 10.0) * 0.58
        a = i * math.pi * (3.0 - math.sqrt(5.0)) + rng.uniform(-0.2, 0.2)
        r = rng.uniform(0.050, 0.115)
        _chip(b, math.cos(a) * rn, math.sin(a) * rn, r,
              rng.uniform(0.030, 0.070), rng.uniform(0.0, math.tau), rng,
              _pick(rng, ((0.4, GRAVEL["mid"]), (0.3, GRAVEL["light"]),
                          (0.2, GRAVEL["dark"]), (0.1, GRAVEL["warm"]))),
              sides=4, jag=0.26, tilt=rng.uniform(0.0, math.tau))
    _fit(b, xr=(-0.620, 0.620), yr=(-0.070, 0.090), zr=(-0.620, 0.620))
    return b, "qt_cover_gravel_scatter"


def build_gravel_boulder(seed=931):
    """大石块 0.68 × 0.62 m：三环碎面 + 顶盖，暖石色。"""
    rng = random.Random(seed)
    b = Q.QB()
    sides = 6
    rings = []
    for k, (t, rs) in enumerate(((0.0, 1.0), (0.34, 1.03), (0.70, 0.94), (1.0, 0.66))):
        row = []
        for i in range(sides):
            a = i / sides * math.tau + 0.3
            rr = 0.34 * rs * (1.0 + rng.uniform(-0.10, 0.10))
            row.append(b.v(math.cos(a) * rr, 0.14 * t, math.sin(a) * rr * 0.91))
        rings.append(row)
    for k in range(len(rings) - 1):
        lo, hi = rings[k], rings[k + 1]
        for i in range(sides):
            j = (i + 1) % sides
            a = (i + 0.5) / sides * math.tau
            lit = 0.80 + 0.28 * (0.5 + 0.5 * math.cos(a - 3.9))
            b.quad(lo[i], hi[i], hi[j], lo[j], sh(GRAVEL["warm"], lit))
    # 顶盖 / 底封口：走同一套中心扇形（六棱 3 片，绝不出三角面）
    _cap(b, rings[-1], 0.165, sh(GRAVEL["light"], 1.06), up=True)
    _cap(b, rings[0], 0.0, sh(GRAVEL["dark"], 0.80), up=False)
    _fit(b, xr=(-0.340, 0.340), yr=(-0.130, 0.430), zr=(-0.310, 0.310))
    return b, "qt_cover_gravel_boulder"


BUILDERS = [
    ("scree_bed_a", lambda: build_scree_bed(1001)),
    ("scree_bed_b", lambda: build_scree_bed(1002, extent=1.159)),
    ("scree_chunk", build_scree_chunk),
    ("scree_shard", build_scree_shard),
    ("gravel_bed_a", lambda: build_gravel_bed(2001)),
    ("gravel_bed_b", lambda: build_gravel_bed(2002, cells=12)),
    ("gravel_scatter", build_gravel_scatter),
    ("gravel_boulder", build_gravel_boulder),
]


def _render(png, glb, res=(760, 760), yaw=34.0, pitch=34.0, dist=2.2):
    from mathutils import Vector
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=glb)
    obs = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    sc = bpy.context.scene
    mn, mx = [1e9] * 3, [-1e9] * 3
    for o in obs:
        for v in o.data.vertices:
            w = o.matrix_world @ v.co
            for i in range(3):
                mn[i] = min(mn[i], w[i])
                mx[i] = max(mx[i], w[i])
    ctr = [(mn[i] + mx[i]) * 0.5 for i in range(3)]
    size = max(mx[i] - mn[i] for i in range(3)) or 1.0
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.lens = 52.0
    d = size * dist
    el, ang = math.radians(pitch), math.radians(yaw)
    cam.location = (ctr[0] + d * math.cos(el) * math.sin(ang),
                    ctr[1] - d * math.cos(el) * math.cos(ang),
                    ctr[2] + d * math.sin(el))
    cam.rotation_euler = (Vector(ctr) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    for name, rot, en in (("Sun", (54, 0, 38), 3.4), ("Fill", (-52, 0, -135), 1.1)):
        ld = bpy.data.lights.new(name, type='SUN')
        ld.energy = en
        ld.angle = math.radians(3 if name == "Sun" else 45)
        lo = bpy.data.objects.new(name, ld)
        sc.collection.objects.link(lo)
        lo.rotation_euler = tuple(math.radians(x) for x in rot)
    w = bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.42, 0.47, 0.52, 1)
    bg.inputs[1].default_value = 1.0
    bpy.ops.mesh.primitive_plane_add(size=size * 8,
                                     location=(ctr[0], ctr[1], mn[2] - 0.002))
    gp = bpy.context.object
    gm = bpy.data.materials.new("Ground")
    gm.use_nodes = True
    gb = gm.node_tree.nodes["Principled BSDF"]
    gb.inputs["Base Color"].default_value = (0.20, 0.19, 0.17, 1)
    gb.inputs["Roughness"].default_value = 1.0
    gp.data.materials.append(gm)
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.engine = 'CYCLES'
    sc.cycles.samples = 24
    sc.cycles.use_denoising = True
    sc.render.filepath = png
    bpy.ops.render.render(write_still=True)


def main():
    os.makedirs(EXPORT_DIR, exist_ok=True)
    made = []
    for key, fn in BUILDERS:
        if ONLY and key not in ONLY:
            continue
        b, name = fn()
        mat = Q.qmat(name + "_mat", rough=0.96)
        ob = Q.build(name, b, mat)
        tris = sum(len(p.vertices) - 2 for p in ob.data.polygons)
        mn = [min(p[i] for p in b.pos) for i in range(3)]
        mx = [max(p[i] for p in b.pos) for i in range(3)]
        print(f"[cover] {key:14s} quads={len(b.q):4d} tris={tris:5d} "
              f"size=({mx[0]-mn[0]:.3f},{mx[2]-mn[2]:.3f},{mx[1]-mn[1]:.3f}) "
              f"y=[{mn[2]:.3f},{mx[2]:.3f}]")
        made.append((key, name, ob))
    for key, name, ob in made:
        glb = os.path.join(EXPORT_DIR, name + ".glb")
        ok = Q.export_glb(glb, [ob])
        print(f"[export] {glb} ok={ok} bytes={os.path.getsize(glb) if ok else 0}")
    if PREVIEW_DIR and made:
        os.makedirs(PREVIEW_DIR, exist_ok=True)
        for key, name, _ob in made:
            png = os.path.join(PREVIEW_DIR, name + ".png")
            _render(png, os.path.join(EXPORT_DIR, name + ".glb"))
            print(f"[preview] {png}")


if __name__ == "__main__":
    main()
