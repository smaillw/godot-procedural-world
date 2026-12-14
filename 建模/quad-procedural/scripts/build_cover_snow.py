# -*- coding: utf-8 -*-
"""雪原覆盖资产（2026-12-02）：雪壳砖 / 雪堆边缘 / 薄雪碎石露出。

独立于 build_quad_set.py：只 import quad_lib，不改既有资产表与 world_gen。
沿用项目块面契约：纯四边形、逐面顶点色、平直着色、零贴图/UV。

用法：
  blender.exe --background --factory-startup --python build_cover_snow.py -- \
      --export D:/游戏/建模/godot/assets/quad \
      --preview-dir D:/游戏/建模/godot/docs/cover_snow_20261202 \
      [--only crust,drift,gravel]

产出：
  qt_snow_crust.glb   224 tri / 4.0 m 砖（10×10 底板 200 + 2 道长风蚀脊 24）
  qt_snow_drift.glb    62 tri / 2.8×2.0 m 雪堆边缘（含 3 个下风檐口）
  qt_snow_gravel.glb   90 tri / 2.0×1.4 m 薄雪碎石（4 石 + 2 碎屑 + 2 雪帽）
"""
import sys, os, math, random
import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import quad_lib as Q

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


EXPORT_DIR = arg("--export", r"D:\游戏\建模\godot\assets\quad")
PREVIEW_DIR = arg("--preview-dir", "")
ONLY = [s.strip() for s in arg("--only", "").split(",") if s.strip()]
os.makedirs(EXPORT_DIR, exist_ok=True)
if PREVIEW_DIR:
    os.makedirs(PREVIEW_DIR, exist_ok=True)

# ── 色板（与 build_quad_set.py 的雪族同源，只取少量，避免整库依赖） ──
C_SNOW = Q.hexc("#DCE6EC")      # 雪面主色（偏冷白，不是纯白）
C_SNOW_P = Q.hexc("#E8F0F4")    # 压实雪 / 亮脊
C_STONE_W = Q.hexc("#887358")   # 暖灰石（薄雪下露出的碎石）
C_STONE = Q.hexc("#767585")     # 冷灰石
C_RUIN = Q.hexc("#948C7F")      # 浅石灰（碎石亮面）


def sh(c, k):
    return tuple(min(1.0, x * k) for x in c)


def _center_xz(b):
    xs = [p[0] for p in b.pos]
    zs = [-p[1] for p in b.pos]
    dx = (min(xs) + max(xs)) * 0.5
    dz = (min(zs) + max(zs)) * 0.5
    b.pos = [(p[0] - dx, p[1] + dz, p[2]) for p in b.pos]
    return b


def _quad_facing(b, pts, col, out_dir):
    """按目标外法线决定绕序：pts 是建模坐标 [(x,y,z), ...]。"""
    p0, p1, p2 = pts[0], pts[1], pts[2]
    ax, ay, az = p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]
    bx, by, bz = p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2]
    nx = ay * bz - az * by
    ny = az * bx - ax * bz
    nz = ax * by - ay * bx
    if nx * out_dir[0] + ny * out_dir[1] + nz * out_dir[2] < 0.0:
        pts = list(reversed(pts))
    ids = [b.v(*p) for p in pts]
    b.quad(ids[0], ids[1], ids[2], ids[3], col)


# ══════════════════════════════════════════════════════════════════
# 1) qt_snow_crust：3.4 m 压实雪砖
# ══════════════════════════════════════════════════════════════════
def build_snow_crust(seed=311):
    """4.0×4.0 m 雪壳砖：10×10 底板 + 2 道长风蚀脊，共 112 quad / 224 tri。

    底板边缘 y=0 钉死、内部 0.01~0.08 m 起伏：相邻砖重叠 0.4 m，边缘沉进
    对方曲面，近景看不到拼缝。风蚀脊全部沿局部 +X（集成时整块砖按主风向
    旋转），脊高 1.8~3.2 cm、宽 10~20 cm，读作 sastrugi 而不是草叶。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 10×10 格：格宽 0.34 m，边缘只用**最外一格**收坡。砖搭接 0.8 m，
    # 邻砖的内部盖住这道 0.34 m 收坡，俯视不再出现一格一格的接缝。
    n = 10
    half = 2.00
    step = (half * 2.0) / n

    def h_at(i, j):
        if i <= 0 or i >= n or j <= 0 or j >= n:
            return 0.0
        u = float(i) / n
        v = float(j) / n
        h = 0.045
        h += 0.020 * math.sin(u * math.tau * 1.10 + 0.6) * math.cos(v * math.tau * 0.85 - 0.3)
        h += 0.010 * math.sin(u * math.tau * 2.05 + 1.9) * math.sin(v * math.tau * 1.65 + 0.7)
        return max(0.012, h)

    def h_bilin(x, z):
        fx = (x + half) / step
        fz = (z + half) / step
        i = max(0, min(n - 1, int(math.floor(fx))))
        j = max(0, min(n - 1, int(math.floor(fz))))
        tx = max(0.0, min(1.0, fx - i))
        tz = max(0.0, min(1.0, fz - j))
        h00 = h_at(i, j)
        h10 = h_at(i + 1, j)
        h01 = h_at(i, j + 1)
        h11 = h_at(i + 1, j + 1)
        return (h00 * (1 - tx) + h10 * tx) * (1 - tz) + (h01 * (1 - tx) + h11 * tx) * tz

    # ---- 底板：8×8 格，法线朝上（沿用 qt_lawn 的绕序） ----
    idx = []
    for j in range(n + 1):
        row = []
        for i in range(n + 1):
            row.append(b.v(-half + step * i, h_at(i, j), -half + step * j))
        idx.append(row)
    for j in range(n):
        for i in range(n):
            hy = (h_at(i, j) + h_at(i + 1, j) + h_at(i, j + 1) + h_at(i + 1, j + 1)) * 0.25
            # 高处亮、低处冷一档：只动明度/微蓝，不引入第二种材质
            col = sh(C_SNOW, 0.84 + 1.9 * hy)
            b.quad(idx[j][i], idx[j + 1][i], idx[j + 1][i + 1], idx[j][i + 1], col)

    # ---- 风蚀脊：2 道长脊，每道 6 quad = 12 tri（200 + 24 = 224 tri / 砖） ----
    # 4 m 砖按 2.2 m 格搭接，重叠区会把脊叠 2~3 层；短而多的脊在实机近景
    # 是一地平行白签。改成「少而长」：脊跨 1.8~2.4 m，相邻砖同向，接成
    # 连续 sastrugi 线；高度压到 1~2 cm，只做风蚀纹理不抢剪影。
    # 横截面 = 左基 / 脊顶 / 右基；沿 +X 两段；两端各 1 个封口 quad。
    for _k in range(2):
        cx = rng.uniform(-0.55, 0.55)
        cz = rng.uniform(-1.10, 1.10)
        ln = rng.uniform(1.80, 2.40)
        w = rng.uniform(0.18, 0.27)
        hh = rng.uniform(0.010, 0.019)
        ang = rng.uniform(-0.10, 0.10)       # 与主风向的小偏角
        ca, sa = math.cos(ang), math.sin(ang)
        secs = []
        for t in (0.0, 0.5, 1.0):
            sx = cx + (t - 0.5) * ln * ca
            sz = cz + (t - 0.5) * ln * sa
            wob = math.sin(t * math.pi) * rng.uniform(-0.03, 0.03)
            px, pz = -sa, ca
            left = (sx - px * w * 0.5 + px * wob, sz - pz * w * 0.5 + pz * wob)
            right = (sx + px * w * 0.5 + px * wob, sz + pz * w * 0.5 + pz * wob)
            crest = (sx + px * wob, sz + pz * wob)
            base = h_bilin(sx, sz)
            secs.append(((left[0], base + 0.001, left[1]),
                         (crest[0], base + hh, crest[1]),
                         (right[0], base + 0.001, right[1]),
                         (crest[0], base, crest[1])))
        for s in range(2):
            A0, C0, R0, B0 = secs[s]
            A1, C1, R1, B1 = secs[s + 1]
            # 左坡 / 右坡：朝上
            _quad_facing(b, [A0, C0, C1, A1], sh(C_SNOW, 0.94), (0, 1, 0))
            _quad_facing(b, [C0, R0, R1, C1], sh(C_SNOW, 0.90), (0, 1, 0))
        # 两端封口（外侧），用基中心点收成 4 边面
        _quad_facing(b, [secs[0][0], secs[0][3], secs[0][2], secs[0][1]],
                     sh(C_SNOW, 0.78), (-1, 0, 0))
        _quad_facing(b, [secs[2][0], secs[2][3], secs[2][2], secs[2][1]],
                     sh(C_SNOW, 0.78), (1, 0, 0))

    _center_xz(b)
    return b, "qt_snow_crust"


# ══════════════════════════════════════════════════════════════════
# 2) qt_snow_drift：雪堆边缘过渡件
# ══════════════════════════════════════════════════════════════════
def build_snow_drift(seed=317):
    """2.8×2.0 m 雪堆边缘：迎风缓坡 → 脊线 → 下风檐口，共 31 quad / 62 tri。

    局部 +Z = 下风侧（陡边/檐口），集成时把 +Z 对准雪场梯度下降方向。
    外圈 y=0 埋入地面；中圈 0.09 m；脊圈 0.25~0.29 m；内圈封顶。
    下风侧 3 片薄檐口打断直边，让雪堆边缘不是一条切线。
    """
    rng = random.Random(seed)
    b = Q.QB()
    seg = 8
    rx, rz = 1.40, 0.95
    step = math.tau / seg

    def ring(scale, y_base, jag, ox=0.0, oz=0.0, yjit=0.0):
        pts = []
        for i in range(seg):
            a = -i * step                     # 与 QB.frustum 同向（外法线朝外）
            k = 1.0 + rng.uniform(-jag, jag)
            y = y_base + (rng.uniform(-yjit, yjit) if yjit > 0.0 else 0.0)
            pts.append((ox + math.cos(a) * rx * scale * k,
                        y,
                        oz + math.sin(a) * rz * scale * k))
        return pts

    outer = ring(1.00, 0.0, 0.055)
    mid = ring(0.72, 0.088, 0.045, yjit=0.018)
    crest = ring(0.36, 0.252, 0.06, ox=0.16, yjit=0.022)
    # 内圈 4 点：取脊圈每隔一个点，绕脊心向内收 0.45
    inner = []
    for k in range(4):
        p = crest[2 * k]
        inner.append((0.16 + (p[0] - 0.16) * 0.45, 0.258, p[2] * 0.45))

    lo = [b.v(*p) for p in outer]
    md = [b.v(*p) for p in mid]
    cr = [b.v(*p) for p in crest]
    inn = [b.v(*p) for p in inner]
    # 外圈 → 中圈（侧壁）
    for i in range(seg):
        j = (i + 1) % seg
        b.quad(lo[i], md[i], md[j], lo[j], sh(C_SNOW, 0.84))
    # 中圈 → 脊圈（上坡面）
    for i in range(seg):
        j = (i + 1) % seg
        b.quad(md[i], cr[i], cr[j], md[j], sh(C_SNOW, 0.96))
    # 脊圈 → 内圈（顶面）：8 个 quad 连接，拓扑与 _patch_blob 同式
    for i in range(seg):
        b.quad(inn[i // 2], cr[i], cr[(i + 1) % seg], inn[(i // 2 + 1) % 4],
               sh(C_SNOW_P, 1.01))
    # 中心封口
    b.quad(inn[0], inn[1], inn[2], inn[3], sh(C_SNOW_P, 1.03))

    # ---- 下风檐口：局部 +Z 侧 3 片薄板（顶 + 底） ----
    for k, ang in enumerate((-0.42, 0.0, 0.42)):
        a = math.pi * 0.5 + ang
        ca, sa = math.cos(a), math.sin(a)
        px, pz = -sa, ca
        # 内缘压进中圈（r≈0.60 / y≈0.135），外缘才探出去；否则内缘悬在
        # 坡面上方 10 cm，近景读成三块 detached 白板。
        r0 = 0.60
        r1 = 1.04 + 0.05 * k
        y0 = 0.135
        y1 = 0.055
        w0 = 0.24
        w1 = 0.17
        p = []
        for (r, y, w) in ((r0, y0, w0), (r1, y1, w1)):
            cxp, czp = ca * rx * r, sa * rz * r
            p.append((cxp - px * w, y, czp - pz * w))
            p.append((cxp + px * w, y, czp + pz * w))
        top = [p[0], p[1], p[3], p[2]]
        _quad_facing(b, top, sh(C_SNOW_P, 1.01), (0, 1, 0))
        bot = [(x, y - 0.018, z) for (x, y, z) in top]
        _quad_facing(b, bot, sh(C_SNOW, 0.70), (0, -1, 0))

    _center_xz(b)
    return b, "qt_snow_drift"


# ══════════════════════════════════════════════════════════════════
# 3) qt_snow_gravel：薄雪下的碎石露出
# ══════════════════════════════════════════════════════════════════
def build_snow_gravel(seed=331):
    """2.0×1.4 m 薄雪碎石片：雪膜 34 tri + 4 石 48 tri + 2 碎屑 4 tri + 2 雪帽 4 tri = 90 tri。

    「薄雪」不是一块白板：雪膜只有 3 cm 厚、边缘收薄到 0；4 颗碎石从雪里
    顶出来（2 颗带雪帽），读作风蚀窗 / 雪薄处的碎石露出。
    """
    rng = random.Random(seed)
    b = Q.QB()
    seg = 8
    rx, rz = 0.95, 0.70
    step = math.tau / seg
    outer = []
    for i in range(seg):
        a = -i * step
        k = 1.0 + rng.uniform(-0.10, 0.10)
        outer.append((math.cos(a) * rx * k, 0.0, math.sin(a) * rz * k))
    lip = [(p[0] * 0.965, 0.024 + rng.uniform(-0.004, 0.004), p[2] * 0.965) for p in outer]
    # 内圈 4 点（每隔一个外点，收 0.46）
    inner_pts = [outer[2 * k] for k in range(4)]
    inner = [(p[0] * 0.46, 0.030, p[2] * 0.46) for p in inner_pts]

    lo = [b.v(*p) for p in outer]
    lp = [b.v(*p) for p in lip]
    inn = [b.v(*p) for p in inner]
    for i in range(seg):
        j = (i + 1) % seg
        b.quad(lo[i], lp[i], lp[j], lo[j], sh(C_SNOW, 0.80))     # 薄边侧壁
    for i in range(seg):
        b.quad(inn[i // 2], lp[i], lp[(i + 1) % seg], inn[(i // 2 + 1) % 4],
               sh(C_SNOW_P, 1.00))
    b.quad(inn[0], inn[1], inn[2], inn[3], sh(C_SNOW_P, 1.02))

    # ---- 4 颗碎石（六面体）：(cx, cz, rx, rz, 高) ----
    stones = [(-0.38, 0.10, 0.20, 0.17, 0.140),
              (0.28, -0.24, 0.15, 0.13, 0.160),
              (0.06, 0.36, 0.12, 0.10, 0.110),
              (0.48, 0.26, 0.09, 0.08, 0.090)]
    stone_cols = (C_STONE_W, C_STONE, C_RUIN, C_STONE_W)
    tops = []
    for i, (cx, cz, srx, srz, hgt) in enumerate(stones):
        yaw = rng.uniform(0.0, math.tau)
        pts = []
        for (sx, sz, yy, tp) in ((-1, -1, -0.02, 1.0), (1, -1, -0.02, 1.0),
                                 (1, 1, -0.02, 1.0), (-1, 1, -0.02, 1.0),
                                 (-1, -1, hgt, 0.82), (1, -1, hgt, 0.82),
                                 (1, 1, hgt, 0.82), (-1, 1, hgt, 0.82)):
            jx = rng.uniform(-0.22, 0.22) * srx
            jz = rng.uniform(-0.22, 0.22) * srz
            cs, sn = math.cos(yaw), math.sin(yaw)
            lx = srx * sx * tp + jx
            lz = srz * sz * tp + jz
            pts.append((cx + cs * lx - sn * lz, yy, cz + sn * lx + cs * lz))
        # 六面体（与 build_quad_set.hexa 同绕序）
        v = [b.v(*p) for p in pts]
        faces = [(1, 2, 3, 0), (7, 6, 5, 4), (4, 5, 1, 0),
                 (2, 6, 7, 3), (3, 7, 4, 0), (5, 6, 2, 1)]
        shades = (0.74, 1.02, 1.16, 0.88, 1.20, 0.66)
        for f, k in zip(faces, shades):
            b.quad(v[f[0]], v[f[1]], v[f[2]], v[f[3]], sh(stone_cols[i], k))
        tops.append((cx, cz, srx, srz, hgt))

    # ---- 2 片小碎屑（单 quad） ----
    for (cx, cz, r) in ((-0.62, -0.34, 0.10), (0.66, -0.02, 0.075)):
        y = 0.033
        b.quad(b.v(cx - r, y, cz - r * 0.7), b.v(cx - r, y, cz + r * 0.7),
               b.v(cx + r, y, cz + r * 0.7), b.v(cx + r, y, cz - r * 0.7),
               sh(C_RUIN, 0.98))

    # ---- 2 颗石头的雪帽（单 quad，略小于石顶） ----
    for (cx, cz, srx, srz, hgt) in (tops[0], tops[2]):
        y = hgt + 0.006
        w = srx * 0.62
        d = srz * 0.62
        b.quad(b.v(cx - w, y, cz - d), b.v(cx - w, y, cz + d),
               b.v(cx + w, y, cz + d), b.v(cx + w, y, cz - d),
               sh(C_SNOW_P, 1.02))

    _center_xz(b)
    return b, "qt_snow_gravel"


BUILDERS = [
    ("crust", build_snow_crust),
    ("drift", build_snow_drift),
    ("gravel", build_snow_gravel),
]


# ══════════════════════════════════════════════════════════════════
# 预览：比 quad_lib.preview 更适合雪面（冷灰地面 + 冷天光，不压成绿底）
# ══════════════════════════════════════════════════════════════════
def preview_snow(png, objs, res=(1100, 800), yaw=34.0, pitch=22.0, dist=2.35, lens=52.0,
                 focus_ctr=None, focus_size=0.0):
    sc = bpy.context.scene
    # 每次预览只留当前资产：否则前三件会叠在同一张图里（预览相机按当前件取景，
    # 但渲染会把旧对象一起渲进去）。
    keep = set(objs)
    for o in list(bpy.data.objects):
        if o in keep:
            continue
        if o.type == 'MESH' or o.name.startswith(("Cam", "Sun", "Fill", "PrevGround")):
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
    if focus_ctr is not None:
        ctr = list(focus_ctr)
    if focus_size > 0.0:
        size = focus_size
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

    # 雪面反照率很高：太阳降到 1.25、补光 0.45，否则 0.8 线性白会整片过曝，
    # 风蚀脊和雪檐的明暗全被削平。
    sd = bpy.data.lights.new("Sun", type='SUN')
    sd.energy = 1.25
    sd.angle = math.radians(3.0)
    so = bpy.data.objects.new("Sun", sd)
    sc.collection.objects.link(so)
    so.rotation_euler = (math.radians(52), 0, math.radians(34))
    fd = bpy.data.lights.new("Fill", type='SUN')
    fd.energy = 0.45
    fd.angle = math.radians(50.0)
    fo = bpy.data.objects.new("Fill", fd)
    sc.collection.objects.link(fo)
    fo.rotation_euler = (math.radians(-50), 0, math.radians(-138))
    w = bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.26, 0.30, 0.35, 1)   # 冷灰蓝天空
    bg.inputs[1].default_value = 0.7

    bpy.ops.mesh.primitive_plane_add(size=size * 16,
                                     location=(ctr[0], ctr[1], mn[2] - 0.006))
    gp = bpy.context.object
    gp.name = "PrevGround"
    gm = bpy.data.materials.new("GroundSnow")
    gm.use_nodes = True
    gb = gm.node_tree.nodes["Principled BSDF"]
    # 深蓝灰台面：雪件边缘/厚度/投影才看得出来；用雪色台面会把白件吞掉
    gb.inputs["Base Color"].default_value = (0.16, 0.19, 0.23, 1)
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
    print("[preview]", png)


# ── 布局预览：把三类资产按游戏密度摆到一块 15×15 m 雪面上 ──
def _append_instance(dst, src, x, z, yaw, scale, tone, y_off=0.0):
    """把 src 的四边形按 绕竖轴 yaw + 缩放 + 平移 + 色调 合并进 dst。"""
    base = len(dst.pos)
    c, s = math.cos(yaw), math.sin(yaw)
    for (bx, by, bz) in src.pos:          # QB 内部 = Blender (x, -z, y)
        xw = c * bx + s * by
        yw = -s * bx + c * by
        dst.pos.append((x + scale * xw, -(z + scale * yw), bz * scale + y_off))
    for (a, b_, c2, d, col) in src.q:
        dst.quad(base + a, base + b_, base + c2, base + d,
                 tuple(min(1.0, v * tone) for v in col))
    return dst


def build_layout_preview():
    crust, _ = build_snow_crust(311)
    drift, _ = build_snow_drift(317)
    gravel, _ = build_snow_gravel(331)
    b = Q.QB()
    wind = 0.35
    step = 2.2          # 与 cover_snow.gd 的 CRUST_STEP 一致：砖宽 4.0 → 搭接 1.8
    c, s = math.cos(wind), math.sin(wind)

    def edge_x(z):
        # 一条蛇形雪缘：右侧是雪原，左侧露地；±0.3 m 抖动避免直切线
        return 0.9 + 0.75 * math.sin(z * 0.55) + 0.28 * math.sin(z * 1.7 + 0.8)

    # 风对齐格：砖的局部轴与格轴一致，搭接才真正互相盖住（斜摆格会露锯齿）
    for iv in range(-8, 9):
        for iu in range(-8, 9):
            lx = iu * step
            lz = iv * step
            x = lx * c - lz * s
            z = lx * s + lz * c
            ex = edge_x(z)
            if x < ex - 0.15:
                continue
            e = min(1.0, max(0.0, (x - ex + 0.15) / 1.0))
            _append_instance(b, crust, x, z, wind, 0.94 + 0.06 * e,
                             0.985 + 0.03 * e)
    # 雪缘：沿蛇形边界密排雪堆檐口（0.85 m 一支），用 0.55~1.0 缩放互相压住，
    # 把 2.6 m 砖格形成的台阶盖成连续雪唇。
    for j in range(34):
        z = -14.0 + j * 0.85
        x = edge_x(z)
        dx = edge_x(z + 0.2) - edge_x(z - 0.2)
        yaw = math.atan2(1.0, -dx)   # +Z 对准 +X 一侧，随切线略转
        sc = 0.55 + 0.22 * float((j * 7) % 3)
        _append_instance(b, drift, x + 0.05, z, yaw, sc, 0.99)
        # 第二排在雪侧压一道，边缘厚度更连续
        _append_instance(b, drift, x - 0.55, z + 0.4, yaw + 0.05, sc * 0.82, 1.0)
    # 左侧露地：碎石片沿雪缘外侧散落
    for (x, z, yaw) in ((-4.6, -1.2, 0.3), (-3.9, 2.6, 1.1), (-5.2, 1.0, 2.2),
                        (-2.9, -4.4, 0.6), (-3.4, 4.8, 1.8), (-1.9, 5.9, 0.9)):
        _append_instance(b, gravel, x, z, yaw, 1.0, 0.98)
    _center_xz(b)
    ob = Q.build("qt_snow_layout", b, Q.qmat("QuadVCOL", rough=0.94))
    return ob


def measure(name, b):
    qn = len(b.q)
    mn = [min(p[i] for p in b.pos) for i in range(3)]
    mx = [max(p[i] for p in b.pos) for i in range(3)]
    print(f"[build] {name:16s} quads={qn:4d} tris={qn*2:4d} verts={len(b.pos):4d} "
          f"size=({mx[0]-mn[0]:.2f},{mx[2]-mn[2]:.2f},{mx[1]-mn[1]:.2f}) "
          f"y=[{mn[2]:.3f},{mx[2]:.3f}] "
          f"half=({(mx[0]-mn[0])*0.5:.2f},{(mx[1]-mn[1])*0.5:.2f})")


def main():
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete()
    MAT = Q.qmat("QuadVCOL", rough=0.94)
    made = []
    for key, fn in BUILDERS:
        if ONLY and key not in ONLY:
            continue
        b, name = fn()
        measure(name, b)
        ob = Q.build(name, b, MAT)
        made.append((key, name, ob))
        glb = os.path.join(EXPORT_DIR, name + ".glb")
        ok = Q.export_glb(glb, [ob])
        sz = os.path.getsize(glb) if os.path.exists(glb) else 0
        print(f"[export] {glb} ok={ok} bytes={sz}")
        if PREVIEW_DIR:
            preview_snow(os.path.join(PREVIEW_DIR, name + ".png"), [ob],
                         res=(900, 700), yaw=32, pitch=30, dist=2.55, lens=50)
    if PREVIEW_DIR and (not ONLY or set(ONLY) == {"crust", "drift", "gravel"}):
        ob = build_layout_preview()
        # 只看雪缘这一段：把镜头锁在边界附近，切掉采样场的远端直边
        preview_snow(os.path.join(PREVIEW_DIR, "cover_snow_layout.png"), [ob],
                     res=(1280, 860), yaw=38, pitch=32, dist=1.35, lens=48,
                     focus_ctr=(1.0, 0.0, 0.0), focus_size=17.0)
    print(f"[done] assets={len(made)} dir={EXPORT_DIR} preview={PREVIEW_DIR}")


main()
