"""道具/物品程序化生成器 — 鱼 / 肉排 / 鸡腿 / 浆果 / 矿石 / 骨头。

沿用 grass·harvest 同一套饥荒描边管线：
    纯 bpy、MeshBatch 按材质合批、Inverted Hull 反壳描边、
    去饱和大地色系 + 关键暖色点睛。
复用 game_harvest.py 的共享设施（tube_geo / 相机灯光 / 渲染 / 地面）。

尺度按"掉落物"级别（0.05~0.4m）。造型要点：
    · 主体用较密的低模球 + 平滑着色 → 反壳描边沿平均法线均匀外扩，
      不会像平面着色低模那样反壳穿插露黑斑；
    · 形状偏大可读（大眼、厚轮廓），饰件（脂肪纹/矿粒/骨柄）半嵌露头。

运行：
    blender --background --factory-startup --python game_item.py -- --all
    blender --background --factory-startup --python game_item.py -- --lineup lineup.png
    blender --background --factory-startup --python game_item.py -- --variant fish 7 --render p.png
    blender --background --factory-startup --python game_item.py -- --variant meat 3 --export meat.glb
"""

import importlib.util
import math
import os
import random
import sys
import time

import bpy
from mathutils import Matrix, Vector

# ---- 复用采集物管线的共享设施（其内部已加载 grass 管线，gg = 草管线模块）
_HERE = os.path.dirname(os.path.abspath(__file__))


def _load(name, relpath):
    path = os.path.normpath(os.path.join(_HERE, relpath))
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


gh = _load("game_harvest",
           os.path.join("..", "..", "grass-procedural", "scripts", "game_harvest.py"))
gg = gh.gg


# ================================================================ 基础几何 / 变换

def sphere_geo(lat=4, lon=8):
    """极点用三角面收口的低模球。

    注意：面绕序必须朝外（这里显式反向）。渲染时 EEVEE 会自动翻转背面法线，
    所以绕序朝内也看不出问题；但反壳描边是沿 bmesh 顶点法线外扩，
    绕序朝内会让描边壳缩进体内、描边彻底失效。
    """
    verts, faces = [], []
    for i in range(lat + 1):
        th = math.pi * i / lat
        for j in range(lon):
            ph = 2.0 * math.pi * j / lon
            verts.append((math.sin(th) * math.cos(ph),
                          math.sin(th) * math.sin(ph),
                          math.cos(th)))
    for i in range(lat):
        for j in range(lon):
            a = i * lon + j
            b = i * lon + (j + 1) % lon
            c = (i + 1) * lon + j
            d = (i + 1) * lon + (j + 1) % lon
            if i == 0:
                faces.append((a, c, d))
            elif i == lat - 1:
                faces.append((a, d, b))
            else:
                faces.append((a, c, d, b))
    return verts, faces


def place(mesh, mat, geo, loc=(0, 0, 0), scale=(1, 1, 1),
          rz=0.0, ry=0.0, rx=0.0):
    """局部几何：先按局部轴缩放 → 再 Rz·Ry·Rx 旋转 → 再平移。"""
    v0, f0 = geo
    m = (Matrix.Rotation(rz, 3, 'Z') @ Matrix.Rotation(ry, 3, 'Y')
         @ Matrix.Rotation(rx, 3, 'X'))
    L = Vector(loc)
    tv = [tuple(m @ Vector((v[0] * scale[0], v[1] * scale[1],
                            v[2] * scale[2])) + L) for v in v0]
    mesh.add(mat, tv, f0)
    return tv


def _shade(verts, rng=None, lo=0.62, hi=1.0, power=0.8):
    """按高度给顶点色做明暗渐变（烘进 COLOR_0，Godot 里当 albedo 乘数）。

    物品没有 AO、没有贴图，材质又是"一个部件一个常数色"，所以表面完全没有
    明暗信息。这里把"上亮下暗"和一点随机噪声烘进顶点色，是最便宜的可读性补丁。
    """
    if not verts:
        return []
    zs = [p[2] for p in verts]
    z0, z1 = min(zs), max(zs)
    hz = max(1e-6, z1 - z0)
    out = []
    for p in verts:
        t = (p[2] - z0) / hz
        k = lo + (hi - lo) * (t ** power)
        if rng is not None:
            k *= 1.0 + rng.uniform(-0.045, 0.045)
        out.append((k, k, k))
    return out


def _facet_solid(verts, faces, rng=None, lo=0.42, hi=1.0, seed_k=0.05):
    """逐面复制顶点 + 按面法线定亮度 → 硬边小面（打制石/晶体的解理面）。

    平滑顶点色会把棱面渐变糊掉，所以这里每个面独占 3–4 个顶点、共用一个常数色。
    返回 (vs, fs, cols)，可直接喂 mesh.add(..., colors=cols)。
    """
    vs, fs, cols = [], [], []
    for f in faces:
        pts = [verts[i] for i in f]
        n = len(pts)
        ux, uy, uz = (pts[1][0] - pts[0][0], pts[1][1] - pts[0][1],
                      pts[1][2] - pts[0][2])
        vx, vy, vz = (pts[2][0] - pts[0][0], pts[2][1] - pts[0][1],
                      pts[2][2] - pts[0][2])
        nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
        ln = math.sqrt(nx * nx + ny * ny + nz * nz) or 1.0
        nx, ny, nz = nx / ln, ny / ln, nz / ln
        k = lo + (hi - lo) * (0.5 + 0.5 * max(-1.0, min(1.0, nz)))
        k += (0.5 - 0.5 * abs(ny)) * 0.10              # 侧面略暗
        if rng is not None:
            k *= 1.0 + rng.uniform(-seed_k, seed_k)
        k = max(0.0, min(1.0, k))
        base = len(vs)
        vs.extend(pts)
        fs.append(tuple(range(base, base + n)))
        cols.extend([(k, k, k)] * n)
    return vs, fs, cols


def place_shaded(mesh, mat, geo, loc=(0, 0, 0), scale=(1, 1, 1),
                 rz=0.0, ry=0.0, rx=0.0, lo=0.66, hi=1.0, rng=None):
    """place() 的带顶点色版本。"""
    v0, f0 = geo
    m = (Matrix.Rotation(rz, 3, 'Z') @ Matrix.Rotation(ry, 3, 'Y')
         @ Matrix.Rotation(rx, 3, 'X'))
    L = Vector(loc)
    tv = [tuple(m @ Vector((v[0] * scale[0], v[1] * scale[1],
                            v[2] * scale[2])) + L) for v in v0]
    mesh.add(mat, tv, f0, colors=_shade(tv, rng, lo, hi))
    return tv


def blade(rng, h, width, bend=0.0, twist=0.25, segs=5):
    """平面 ribbon（鳍/叶）：+Z 生长、+X 侧弯、宽度沿 X 展开。"""
    v, f, _ = gg.blade_geometry(rng, h, width,
                                dict(segs=segs, bend=bend, droop=0.0,
                                     sway=0.0, twist=twist))
    return v, f


def jitter_sphere(rng, lat, lon, amp):
    """径向抖动球（岩块/肉排的有机形状）。

    抖动系数按顶点坐标算出（位置相关），而不是逐顶点独立随机 —— 球体两极
    的 lon 个顶点坐标完全相同，独立随机会把它们抖散成尖刺（描边壳在外扩时
    露出黑色锯齿）；位置相关则让重合顶点得到同一个值，保持水密圆润。
    """
    v0, f0 = sphere_geo(lat, lon)
    o = (rng.uniform(0, 10), rng.uniform(0, 10), rng.uniform(0, 10))
    out = []
    for p in v0:
        k = 1.0 + amp * (math.sin((p[0] + o[0]) * 3.1) *
                         math.cos((p[1] + o[1]) * 2.7) *
                         math.sin((p[2] + o[2]) * 3.7))
        out.append((p[0] * k, p[1] * k, p[2] * k))
    return out, f0


# ================================================================ 鱼

def build_fish(rng, mesh, M):
    """鱼：侧扁纺锤身体 + 上下叉尾 + 背鳍/胸鳍 + 大眼。体轴局部沿 X，头 +X。

    鳍统一用压扁的八面体（菱形），绕序朝外、描边可靠，比 ribbon 叶片更像鳍。
    """
    L, H, W = 0.235, 0.180, 0.096
    lift = H * 0.5 * 0.94

    v0, f0 = sphere_geo(7, 14)
    m = Matrix.Rotation(math.pi * 0.5, 3, 'Y')       # 球的极轴转到 X
    body = []
    for p in v0:
        q = m @ Vector(p)
        t = (q.x + 1.0) * 0.5                        # 0=尾 1=头
        s = 1.0
        if t < 0.44:                                 # 尾柄收细
            s = 0.14 + 0.86 * (t / 0.44) ** 0.85
        if t > 0.80:                                 # 头端收圆
            s *= 1.0 - 0.42 * ((t - 0.80) / 0.20) ** 2
        belly = 1.0 + 0.16 * max(0.0, -q.z)          # 腹部略鼓
        top = 1.0 - 0.07 * max(0.0, q.z)             # 背脊略平
        body.append((q.x * L * 0.5, q.y * W * 0.5 * s,
                     q.z * H * 0.5 * s * belly * top))
    body = [(x, y, z + lift) for x, y, z in body]
    # 背腹双色：按面心高度拆面（鱼类经典的背深腹浅配色，侧视可读性大增）
    back_f, belly_f = [], []
    for f in f0:
        cz = sum(body[i][2] for i in f) / len(f)
        (belly_f if cz < lift - H * 0.06 else back_f).append(f)
    mesh.add(M["body"], body, back_f)
    mesh.add(M["belly"], body, belly_f)

    # 尾鳍：上下两片菱形鳍 → 叉尾（XZ 平面、Y 方向很薄）
    for sgn in (-1, 1):
        place(mesh, M["fin"], gg.octa_geo(),
              loc=(-L * 0.50, 0.0, lift + sgn * H * 0.15),
              scale=(0.074, 0.007, 0.056),
              ry=math.radians(24) * sgn)
    # 背鳍：背上竖立的菱形鳍
    place(mesh, M["fin"], gg.octa_geo(),
          loc=(-L * 0.02, 0.0, lift + H * 0.44),
          scale=(0.058, 0.007, 0.048), ry=math.radians(-15))
    # 大眼：头侧两颗嵌球 + 高光
    for sgn in (-1, 1):
        place(mesh, M["eye"], sphere_geo(5, 10),
              loc=(L * 0.235, sgn * W * 0.37, lift + H * 0.15),
              scale=(0.022, 0.020, 0.022))
        place(mesh, M["eye_hi"], sphere_geo(4, 8),
              loc=(L * 0.258, sgn * W * 0.46, lift + H * 0.21),
              scale=(0.008, 0.008, 0.008))


# ================================================================ 肉排

def build_meat(rng, mesh, M):
    """肉排：带棱厚片 + 顶面脂肪纹 + 一端突出的骨头。"""
    v0, f0 = sphere_geo(7, 14)
    slab = []
    for p in v0:
        th = math.atan2(p[1], p[0])
        k = 1.0 + 0.17 * math.sin(th * 2.0) + 0.10 * math.sin(th * 5.0 + 1.1)
        slab.append((p[0] * k, p[1] * k * 0.86, p[2] *
                     (1.0 + 0.10 * max(0.0, p[0]))))
    sx, sy, sz = 0.118, 0.090, 0.050
    v = [(x * sx, y * sy, z * sz + sz * 0.80) for x, y, z in slab]
    mesh.add(M["meat"], v, f0)

    # 脂肪纹：半嵌在顶面的浅色薄条
    for _ in range(3):
        a = rng.uniform(0, 6.283)
        f = rng.uniform(0.25, 0.62)
        zc = sz * 0.80 + sz * math.sqrt(max(0.0, 1.0 - f * f)) * 0.99
        place(mesh, M["fat"], sphere_geo(3, 8),
              loc=(math.cos(a) * sx * f, math.sin(a) * sy * f, zc),
              scale=(rng.uniform(0.030, 0.048), rng.uniform(0.007, 0.011),
                     0.008), rz=rng.uniform(0, 6.283))
    # 骨头：从一端斜上突出，端头圆钝
    p0 = (sx * 0.70, 0.0, sz * 1.15)
    p1 = (sx * 1.24, 0.010, sz * 1.86)
    vv, ff = gh.tube_geo([p0, p1], [0.014, 0.010], sides=6)
    mesh.add(M["bone"], vv, ff)
    place(mesh, M["bone"], sphere_geo(4, 8), loc=p1,
          scale=(0.016, 0.016, 0.015))


# ================================================================ 鸡腿

def build_drumstick(rng, mesh, M):
    """鸡腿：下鼓上收的肉锤 + 斜侧伸出的骨柄与双圆头。"""
    v0, f0 = sphere_geo(7, 14)
    meat = []
    for p in v0:
        k = 1.0 + 0.34 * max(0.0, -p[2])             # 下部鼓起
        meat.append((p[0] * k, p[1] * k, max(p[2], -0.62)))  # 底面压平贴地
    sx, sy, sz = 0.058, 0.054, 0.072
    z0 = sz
    v = [(x * sx, y * sy, z * sz + z0) for x, y, z in meat]
    mesh.add(M["meat"], v, f0)

    p0 = (0.014, 0.0, z0 + sz * 0.68)
    p1 = (0.066, 0.014, z0 + sz * 1.72)
    vv, ff = gh.tube_geo([p0, p1], [0.011, 0.009], sides=6)
    mesh.add(M["bone"], vv, ff)
    for dy in (-1, 1):
        place(mesh, M["bone"], sphere_geo(4, 8),
              loc=(p1[0], p1[1] + dy * 0.011, p1[2]), scale=(0.015, 0.015, 0.014))


# ================================================================ 浆果

def build_berries(rng, mesh, M):
    """浆果：一堆深红浆果 + 梗 + 3~4 片基生叶。"""
    B = sphere_geo(5, 10)
    n_ring = rng.randint(4, 5)
    for i in range(n_ring):
        a = 2.0 * math.pi * i / n_ring + rng.uniform(-0.30, 0.30)
        d = rng.uniform(0.022, 0.048)
        r = rng.uniform(0.017, 0.023)
        place(mesh, M["berry"], B,
              loc=(math.cos(a) * d, math.sin(a) * d, r * rng.uniform(0.6, 0.95)),
              scale=(r, r, r * 0.93), rz=rng.uniform(0, 6.283))
    for _ in range(rng.randint(2, 3)):               # 顶上堆叠
        a = rng.uniform(0, 6.283)
        d = rng.uniform(0.006, 0.022)
        r = rng.uniform(0.016, 0.021)
        place(mesh, M["berry"], B,
              loc=(math.cos(a) * d, math.sin(a) * d, rng.uniform(0.044, 0.060)),
              scale=(r, r, r * 0.93), rz=rng.uniform(0, 6.283))

    vv, ff = gh.tube_geo([(0.0, 0.0, 0.044), (0.008, 0.005, 0.086)],
                         [0.005, 0.004], sides=5)
    mesh.add(M["stem"], vv, ff)
    for i in range(rng.randint(3, 4)):
        a = 2.0 * math.pi * i / 4 + rng.uniform(-0.4, 0.4)
        tv, tf = blade(rng, rng.uniform(0.040, 0.058), 0.012,
                       bend=0.25, twist=0.25)
        tv = gg.transform_points(tv, rng.uniform(1.05, 1.35), a)
        mesh.add(M["leaf"], [(x, y, z + 0.010) for x, y, z in tv], tf)


# ================================================================ 矿石

def build_ore(rng, mesh, M):
    """矿石：风化岩块 + 表面嵌着的琥珀矿粒 + 地上小碎石。"""
    sx, sy, sz = 0.086, 0.078, 0.062
    z0 = sz * 0.86
    v0, f0 = jitter_sphere(rng, 6, 12, 0.11)
    v = [(x * sx, y * sy, z * sz + z0) for x, y, z in v0]
    mesh.add(M["rock"], v, f0)

    # 矿粒：贴在岩块表面的八面体晶粒（半嵌 → 描边成环，读作"嵌在石头里"）
    for _ in range(rng.randint(5, 7)):
        a = rng.uniform(0, 6.283)
        el = rng.uniform(-0.25, 0.95)
        ce, se = math.cos(el), math.sin(el)
        s = rng.uniform(0.012, 0.021)
        place(mesh, M["nugget"], gg.octa_geo(),
              loc=(math.cos(a) * sx * ce * 0.88,
                   math.sin(a) * sy * ce * 0.88, z0 + sz * se * 0.88),
              scale=(s, s, s * rng.uniform(1.1, 1.5)),
              rz=rng.uniform(0, 6.283), rx=rng.uniform(-0.40, 0.40))
    # 地上小碎石
    for _ in range(rng.randint(2, 3)):
        a = rng.uniform(0, 6.283)
        d = rng.uniform(0.10, 0.15)
        r = rng.uniform(0.015, 0.024)
        place(mesh, M["rock2"], sphere_geo(3, 6),
              loc=(math.cos(a) * d, math.sin(a) * d, r * 0.5),
              scale=(r, r * 0.9, r * 0.7), rz=rng.uniform(0, 6.283))


# ================================================================ 骨头

def build_bone(rng, mesh, M):
    """骨头：微弯骨干 + 两端双圆头。"""
    pts = [(-0.086, 0.0, 0.030), (0.0, 0.005, 0.021), (0.086, 0.0, 0.030)]
    vv, ff = gh.tube_geo(pts, [0.014, 0.012, 0.014], sides=6)
    mesh.add(M["bone"], vv, ff)
    for sgn in (-1, 1):
        for dz in (-1, 1):
            place(mesh, M["bone"], sphere_geo(5, 10),
                  loc=(sgn * 0.094, 0.0, 0.030 + dz * 0.019),
                  scale=(0.021, 0.019, 0.020))


# ================================================================ 蘑菇

def build_mushroom(rng, mesh, M):
    """蘑菇：微弯菌柄 + 半球菌盖 + 盖上斑点，整朵微倾像刚摘下丢在地上。"""
    lean = rng.uniform(0.015, 0.035)                 # 顶点水平偏移（柄高0.058，倾角15~30°）
    a = rng.uniform(0, 6.283)
    dx, dy = math.cos(a) * lean, math.sin(a) * lean
    # 柄用单段直管：多段弯折管在折环处顶点法线方向突变，反壳会自交出黑色交叉纹
    pts = [(0.0, 0.0, 0.0), (dx, dy, 0.058)]
    vv, ff = gh.tube_geo(pts, [0.016, 0.011], sides=7)
    mesh.add(M["stem"], vv, ff)
    top = pts[-1]
    place(mesh, M["cap"], gh.dome_geo(3, 10),
          loc=(top[0], top[1], top[2] - 0.004),
          scale=(0.048, 0.048, 0.034))
    for _ in range(rng.randint(3, 5)):               # 盖上浅色斑点（半嵌）
        th = rng.uniform(0.15, 1.0)
        ph = rng.uniform(0, 6.283)
        loc = (top[0] + 0.048 * math.sin(th) * math.cos(ph) * 0.92,
               top[1] + 0.048 * math.sin(th) * math.sin(ph) * 0.92,
               top[2] - 0.004 + 0.034 * math.cos(th) * 0.96)
        s = rng.uniform(0.008, 0.012)
        place(mesh, M["spot"], sphere_geo(3, 6), loc=loc, scale=(s, s, s * 0.6))


# ================================================================ 蛋

def build_egg(rng, mesh, M):
    """蛋：上窄下圆的干净蛋形（无斑，更图标化）。"""
    v0, f0 = sphere_geo(6, 12)
    egg = []
    for p in v0:
        k = 1.0 - 0.16 * max(0.0, p[2]) + 0.06 * max(0.0, -p[2])   # 顶收底圆
        egg.append((p[0] * k, p[1] * k, p[2]))
    sx, sz = 0.040, 0.052
    v = [(x * sx, y * sx, z * sz + sz * 0.92) for x, y, z in egg]
    mesh.add(M["shell"], v, f0)


# ================================================================ 羽毛

def build_feather(rng, mesh, M):
    """羽毛：弯羽轴（带羽根）+ 两片外缘带缺刻的羽片。"""
    n = 7
    pts = []
    for i in range(n):
        t = i / (n - 1)
        pts.append((-0.088 + 0.172 * t,
                    0.010 * math.sin(t * math.pi),
                    0.007 + 0.030 * t * t))
    vv, ff = gh.tube_geo(pts, [0.0034] * (n - 1) + [0.0021], sides=5)
    mesh.add(M["shaft"], vv, ff, colors=_shade(vv, rng, 0.72, 1.0))
    # 羽根：粗端一小段空心
    vv, ff = gh.tube_geo([(-0.088, 0.0, 0.007), (-0.058, 0.0, 0.0095)],
                         [0.0050, 0.0032], sides=6)
    mesh.add(M["shaft"], vv, ff, colors=_shade(vv, rng, 0.66, 0.92))
    # 羽片：每侧一片，外缘做 5–6 个锯齿（奇偶交替宽度）
    for side in (1, -1):
        vs, fs = [], []
        m = 7
        for i in range(m):
            t = i / (m - 1)
            cx = -0.072 + 0.140 * t
            cz = 0.0085 + 0.030 * t * t
            wid = 0.042 * math.sin((0.16 + 0.80 * t) * math.pi * 0.70)
            wid *= 1.0 if i % 2 == 0 else 0.74
            vs.append((cx, side * 0.0016, cz))
            vs.append((cx + 0.0035, side * 0.0016, cz + wid))
            vs.append((cx + 0.0035, side * 0.0016, cz + wid * 0.62))
        for i in range(m - 1):
            a0, b0, c0 = 3 * i, 3 * i + 1, 3 * i + 2
            a1, b1, c1 = 3 * i + 3, 3 * i + 4, 3 * i + 5
            if side > 0:
                fs.append((a0, b0, b1, a1))
                fs.append((b0, c0, c1, b1))
            else:
                fs.append((a0, a1, b1, b0))
                fs.append((b0, b1, c1, c0))
        mesh.add(M["vane"], vs, fs, colors=_shade(vs, rng, 0.68, 1.0))


# ================================================================ 木头

def build_wood(rng, mesh, M):
    """木头：微弯短原木段（开敞端）+ 两端浅色年轮截面盖住端口。"""
    bend = rng.uniform(0.008, 0.018)
    pts = [(-0.085, 0.0, 0.034), (0.0, bend, 0.038), (0.085, 0.0, 0.034)]
    vv, ff = gh.tube_geo(pts, [0.034, 0.036, 0.034], sides=9, caps=False)
    mesh.add(M["bark"], vv, ff)
    for sgn, i_end in ((-1, 0), (1, len(pts) - 1)):
        e = Vector(pts[i_end])
        d = (Vector(pts[1]) - Vector(pts[0])).normalized() if i_end == 0 \
            else (Vector(pts[-1]) - Vector(pts[-2])).normalized()
        vv, ff = gh.tube_geo([tuple(e - d * 0.002), tuple(e + d * 0.002)],
                             [0.0345, 0.0345], sides=9)
        mesh.add(M["ring"], vv, ff)


# ================================================================ 燧石

def build_flint(rng, mesh, M):
    """燧石：打制石核（三个解理平面压出断面 + 硬边小面）+ 三片剥片。"""
    v0, f0 = sphere_geo(6, 11)
    o1, o2 = rng.uniform(0, 6.283), rng.uniform(0, 6.283)
    core = []
    for p in v0:
        k = 1.0 + 0.22 * math.sin(p[0] * 2.3 + o1) + 0.15 * math.cos(p[1] * 3.1 + o2)
        core.append((p[0] * k, p[1] * k, p[2] * k * 0.72))
    planes = []
    for _ in range(4):
        a = rng.uniform(0.0, 6.283)
        z = rng.uniform(-0.45, 0.60)
        planes.append((math.cos(a), math.sin(a), z, rng.uniform(0.66, 0.92)))
    for i, p in enumerate(core):
        for (nx, ny, nz, d) in planes:
            t = p[0] * nx + p[1] * ny + p[2] * nz
            if t > d:
                s = t - d
                core[i] = (p[0] - nx * s, p[1] - ny * s, p[2] - nz * s)
    sc = (0.058, 0.050, 0.052)
    core = [(x * sc[0], y * sc[1], z * sc[2] + 0.050) for x, y, z in core]
    vs, fs, cols = _facet_solid(core, f0, rng, lo=0.34, hi=1.0)
    mesh.add(M["flint"], vs, fs, colors=cols)
    # 三片剥片
    for _ in range(3):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.062, 0.105)
        s = rng.uniform(0.016, 0.028)
        w = [(0, 0, 0), (s, 0, 0), (s * 0.42, 0, s * 0.24),
             (0, 0.0045, 0), (s, 0.0045, 0), (s * 0.42, 0.0045, s * 0.24)]
        f = [(0, 1, 2), (3, 5, 4), (0, 2, 5, 3), (0, 3, 4, 1), (1, 4, 5, 2)]
        m = Matrix.Rotation(a, 3, 'Z')
        off = Vector((math.cos(a) * d, math.sin(a) * d, 0.0025))
        tv = [tuple(m @ Vector(p) + off) for p in w]
        cvs, cfs, ccols = _facet_solid(tv, f, rng, lo=0.40, hi=0.95)
        mesh.add(M["chip"], cvs, cfs, colors=ccols)


# ================================================================ 紫晶


# ================================================================ 紫晶

def build_gem(rng, mesh, M):
    # 紫晶：六棱晶柱（腰面 + 冠部斜面 + 尖端）硬边小面 + 两颗倾斜卫星 + 碎石托
    base_v, base_f = jitter_sphere(rng, 4, 8, 0.10)
    bv = [(x * 0.048, y * 0.045, z * 0.028 + 0.022) for x, y, z in base_v]
    bvs, bfs, bcols = _facet_solid(bv, base_f, rng, lo=0.40, hi=0.85, seed_k=0.06)
    mesh.add(M["base"], bvs, bfs, colors=bcols)

    def crystal(r, h, n=6):
        vs, fs = [], []
        for i in range(n):
            a = 2.0 * math.pi * i / n
            vs.append((math.cos(a) * r, math.sin(a) * r, 0.0))
        for i in range(n):
            a = 2.0 * math.pi * i / n
            vs.append((math.cos(a) * r * 0.94, math.sin(a) * r * 0.94, h * 0.74))
        for i in range(n):
            a = 2.0 * math.pi * i / n
            vs.append((math.cos(a) * r * 0.44, math.sin(a) * r * 0.44, h * 0.93))
        vs.append((0.0, 0.0, h))
        for i in range(n):
            j = (i + 1) % n
            fs.append((i, j, n + j, n + i))
            fs.append((n + i, n + j, 2 * n + j, 2 * n + i))
            fs.append((2 * n + i, 2 * n + j, 3 * n))
        return vs, fs

    for (cx, cy, r, h, tilt) in ((0.004, 0.0, 0.029, 0.104, 0.0),
                                 (-0.027, 0.013, 0.016, 0.055, 0.26),
                                 (0.022, -0.015, 0.011, 0.036, -0.19)):
        vs, fs = crystal(r, h)
        if tilt:
            m = Matrix.Rotation(tilt, 3, 'Y')
            vs = [tuple(m @ Vector(p)) for p in vs]
        vs = [(p[0] + cx, p[1] + cy, p[2] + 0.024) for p in vs]
        cvs, cfs, ccols = _facet_solid(vs, fs, rng, lo=0.30, hi=1.0, seed_k=0.03)
        mesh.add(M["crystal"], cvs, cfs, colors=ccols)


# ================================================================ 胡萝卜

def build_carrot(rng, mesh, M):
    """胡萝卜：锥形肉质根横躺（根尖 +X）+ 粗端一丛绿叶。"""
    v0, f0 = sphere_geo(6, 12)
    m = Matrix.Rotation(math.pi * 0.5, 3, 'Y')       # 极轴转到 X
    root = []
    for p in v0:
        q = m @ Vector(p)
        t = (q.x + 1.0) * 0.5                        # 0=叶端 1=根尖
        s = (0.22 + 0.78 * (1.0 - t) ** 0.75)        # 叶端粗、根尖细
        qx = max(q.x, -0.78)                         # 球极点也是尖的：粗端压平成钝截面
        root.append((qx * 0.078, q.y * 0.042 * s, q.z * 0.042 * s))
    root = [(x, y, z + 0.038) for x, y, z in root]
    mesh.add(M["root"], root, f0)
    for _ in range(rng.randint(6, 8)):               # 叶丛：外散羽状绿叶
        h = rng.uniform(0.075, 0.115)
        tv, tf = blade(rng, h, 0.012,
                       bend=rng.uniform(0.15, 0.35),
                       twist=rng.uniform(0.2, 0.6), segs=6)
        place(mesh, M["leaf"], (tv, tf),
              loc=(-0.058, 0.0, 0.040),
              rx=rng.uniform(0.5, 1.0), rz=rng.uniform(0, 6.283))


# ================================================================ 南瓜

def build_pumpkin(rng, mesh, M):
    """南瓜：八肋扁球 + 顶端弯把。"""
    v0, f0 = sphere_geo(7, 24)
    body = []
    for p in v0:
        th = math.atan2(p[1], p[0])
        k = 1.0 + 0.17 * math.cos(th * 8.0)          # 经向肋棱（flat 着色显棱线）
        body.append((p[0] * k, p[1] * k, p[2]))
    v = [(x * 0.085, y * 0.085, z * 0.058 + 0.055) for x, y, z in body]
    mesh.add(M["body"], v, f0)
    pts = [(0.0, 0.0, 0.100), (0.012, 0.007, 0.122), (0.028, 0.012, 0.128)]
    vv, ff = gh.tube_geo(pts, [0.012, 0.009, 0.006], sides=6)
    mesh.add(M["stem"], vv, ff)


# ================================================================ 石斧

def build_axe(rng, mesh, M):
    """石斧：微弯木柄 + 楔形打制石刃（后跟厚、刃口薄）+ 三道皮条绑扎。"""
    pts = [(-0.098, 0.0, 0.010), (-0.034, 0.005, 0.016),
           (0.030, 0.006, 0.024), (0.092, 0.0, 0.032)]
    vv, ff = gh.tube_geo(pts, [0.0105, 0.0112, 0.0108, 0.0092], sides=7)
    mesh.add(M["handle"], vv, ff, colors=_shade(vv, rng, 0.62, 1.0))
    # 柄头膨大（防止缠绳滑脱）
    place_shaded(mesh, M["handle"], sphere_geo(4, 8),
                 loc=(-0.100, 0.0, 0.010), scale=(0.0125, 0.0115, 0.0115),
                 lo=0.68, hi=1.0, rng=rng)
    # 石刃：8 顶点楔形（后跟 0.030 厚 / 刃口 0.004 薄），刃线略呈弧形
    bx, bz = 0.096, 0.055
    hd = [
        (bx - 0.034, -0.017, bz - 0.026), (bx - 0.034, 0.017, bz - 0.026),
        (bx - 0.034, 0.017, bz + 0.024), (bx - 0.034, -0.017, bz + 0.024),
        (bx + 0.030, -0.0035, bz - 0.033), (bx + 0.030, 0.0035, bz - 0.033),
        (bx + 0.030, 0.0035, bz + 0.031), (bx + 0.030, -0.0035, bz + 0.031),
    ]
    fs = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2),
          (2, 6, 7, 3), (3, 7, 4, 0)]
    mesh.add(M["head"], hd, fs, colors=_shade(hd, rng, 0.70, 1.0))
    # 刃口：薄薄一条更亮的打制边（贴在前缘）
    edge = [(bx + 0.030, -0.0035, bz - 0.033), (bx + 0.030, 0.0035, bz - 0.033),
            (bx + 0.036, 0.0022, bz - 0.012), (bx + 0.036, -0.0022, bz - 0.012),
            (bx + 0.030, -0.0035, bz + 0.031), (bx + 0.030, 0.0035, bz + 0.031),
            (bx + 0.036, 0.0022, bz + 0.014), (bx + 0.036, -0.0022, bz + 0.014)]
    efs = [(0, 1, 2, 3), (4, 7, 6, 5), (0, 3, 7, 4), (1, 5, 6, 2),
           (0, 4, 5, 1), (3, 2, 6, 7)]
    mesh.add(M["head"], edge, efs, colors=[(1.0, 1.0, 1.0)] * len(edge))
    # 三道皮条绑扎：绕柄与刃跟交界
    for k in range(3):
        z0 = 0.030 + 0.0075 * k
        vv, ff = gh.tube_geo([(0.062 + 0.0065 * k, 0.0, z0),
                              (0.069 + 0.0065 * k, 0.0, z0 + 0.0015)],
                             [0.0150, 0.0150], sides=7)
        mesh.add(M["bind"], vv, ff)


# ================================================================ 火把

def build_torch(rng, mesh, M):
    """火把：微弯木柄 + 焦黑布火头（5 棱）+ 三层火苗 + 五道缠绳。"""
    pts = [(-0.092, 0.0, 0.011), (-0.020, 0.006, 0.017),
           (0.052, 0.0, 0.024), (0.086, 0.0, 0.030)]
    vv, ff = gh.tube_geo(pts, [0.010, 0.011, 0.012, 0.011], sides=7)
    mesh.add(M["stick"], vv, ff, colors=_shade(vv, rng, 0.60, 1.0))
    # 火头：焦黑布卷（5 棱，比柄粗一圈）
    vv, ff = gh.tube_geo([(0.066, 0.0, 0.026), (0.104, 0.0, 0.036)],
                         [0.021, 0.017], sides=5)
    mesh.add(M["wrap"], vv, ff, colors=_shade(vv, rng, 0.22, 0.60))
    # 三层火苗：外焰 ← 中焰 ← 焰心（越内越亮、越短）
    for (dz, rad, mat) in ((0.052, 0.0205, "flame"), (0.062, 0.0115, "flame"),
                           (0.070, 0.0052, "core")):
        vs, fs = [], []
        m = 5
        for i in range(m):
            a = 2.0 * math.pi * i / m
            vs.append((0.104 + math.cos(a) * rad, math.sin(a) * rad,
                       0.036 + dz * 0.40))
        vs.append((0.104, 0.0, 0.036 + dz * 1.62))   # 焰尖
        vs.append((0.104, 0.0, 0.031))               # 焰底
        for i in range(m):
            j = (i + 1) % m
            fs.append((m, i, j))
            fs.append((m + 1, j, i))
        mesh.add(M[mat], vs, fs)
    # 五道缠绳：把火头绑在柄上
    for k in range(5):
        z0 = 0.028 + 0.0062 * k
        vv, ff = gh.tube_geo([(0.060 + 0.0045 * k, 0.0, z0),
                              (0.067 + 0.0045 * k, 0.0, z0 + 0.0012)],
                             [0.0202, 0.0202], sides=7)
        mesh.add(M["stick"], vv, ff)


# ================================================================ 面包

def build_bread(rng, mesh, M):
    """面包：圆胖长 loaf + 顶面两道斜割纹（压扁薄片半嵌贴面，圆管会浮成薯条）。"""
    v0, f0 = jitter_sphere(rng, 6, 12, 0.05)
    v = [(x * 0.088, y * 0.052, z * 0.048 + 0.042) for x, y, z in v0]
    mesh.add(M["loaf"], v, f0)
    for dx in (-0.026, 0.014):
        place(mesh, M["score"], sphere_geo(3, 8),
              loc=(dx, -0.006, 0.0905), scale=(0.030, 0.012, 0.003),
              rz=math.radians(20))


# ================================================================ 绳子

def build_rope(rng, mesh, M):
    """绳子：三圈半紧密细绳卷（螺旋管）+ 顶端甩出的小绳头。"""
    pts = []
    turns, n = 2.5, 44
    for i in range(n + 1):
        t = i / n
        a = turns * 2 * math.pi * t
        pts.append((0.038 * math.cos(a), 0.038 * math.sin(a), 0.008 + 0.045 * t))
    vv, ff = gh.tube_geo(pts, [0.007] * (n + 1), sides=6)
    mesh.add(M["rope"], vv, ff)
    # 绳头：顶圈向外甩出的一小段弯管
    vv, ff = gh.tube_geo([(0.038, 0.0, 0.053), (0.056, 0.010, 0.058),
                          (0.070, 0.015, 0.052)],
                         [0.007, 0.0065, 0.005], sides=6)
    mesh.add(M["rope"], vv, ff)


# ================================================================ 变体定义

def _glow(color, strength, rough=0.35):
    return dict(color=color, rough=rough, emission=color, strength=strength)


VARIANTS = dict(
    fish=dict(
        label="鱼", build=build_fish, yaw=110.0,
        outline=dict(body=0.0065, belly=0.0065, fin=0.0030),
        smooth=("body", "belly", "eye", "eye_hi"),
        colors=dict(body=(0.30, 0.39, 0.37), belly=(0.62, 0.66, 0.60),
                    fin=(0.46, 0.30, 0.25),
                    eye=(0.05, 0.05, 0.06),
                    eye_hi=(0.92, 0.93, 0.95)),
    ),
    meat=dict(
        label="肉排", build=build_meat, yaw=110.0,
        outline=dict(meat=0.0075, fat=0.0035, bone=0.0045),
        smooth=("meat", "fat", "bone"),
        colors=dict(meat=(0.50, 0.09, 0.11), fat=(0.87, 0.79, 0.65),
                    bone=(0.85, 0.80, 0.68)),
    ),
    drumstick=dict(
        label="鸡腿", build=build_drumstick, yaw=0.0,
        outline=dict(meat=0.0075, bone=0.0045),
        smooth=("meat", "bone"),
        colors=dict(meat=(0.54, 0.20, 0.14), bone=(0.85, 0.80, 0.68)),
    ),
    berries=dict(
        label="浆果", build=build_berries, yaw=0.0,
        outline=dict(berry=0.0035, stem=0.0025, leaf=0.0025),
        smooth=("berry", "stem"),
        colors=dict(berry=(0.54, 0.08, 0.14), stem=(0.36, 0.30, 0.16),
                    leaf=(0.30, 0.42, 0.20)),
    ),
    ore=dict(
        label="矿石", build=build_ore, yaw=0.0,
        outline=dict(rock=0.0075, rock2=0.0050, nugget=0.0025),
        smooth=("rock", "rock2"),
        colors=dict(rock=(0.37, 0.35, 0.31), rock2=(0.30, 0.28, 0.25),
                    nugget=_glow((0.78, 0.52, 0.13), 0.45)),
    ),
    bone=dict(
        label="骨头", build=build_bone, yaw=110.0,
        outline=dict(bone=0.0055),
        smooth=("bone",),
        colors=dict(bone=(0.85, 0.80, 0.68)),
    ),
    mushroom=dict(
        label="蘑菇", build=build_mushroom, yaw=0.0,
        outline=dict(stem=0.0030, cap=0.0050, spot=0.0015),
        smooth=("cap", "spot"),
        colors=dict(stem=(0.76, 0.70, 0.60), cap=(0.60, 0.22, 0.14),
                    spot=(0.85, 0.80, 0.66)),
    ),
    egg=dict(
        label="蛋", build=build_egg, yaw=0.0,
        outline=dict(shell=0.0050),
        smooth=("shell",),
        colors=dict(shell=(0.92, 0.87, 0.72)),
    ),
    feather=dict(
        label="羽毛", build=build_feather, yaw=110.0,
        outline=dict(shaft=0.0020, vane=0.0020),
        smooth=("shaft",),
        colors=dict(shaft=(0.78, 0.70, 0.55), vane=(0.48, 0.30, 0.18)),
    ),
    wood=dict(
        label="木头", build=build_wood, yaw=50.0,
        outline=dict(bark=0.0050, ring=0.0040),
        smooth=("bark", "ring"),
        colors=dict(bark=(0.30, 0.22, 0.14), ring=(0.68, 0.56, 0.38)),
    ),
    flint=dict(
        label="燧石", build=build_flint, yaw=0.0,
        outline=dict(flint=0.0050, chip=0.0030),
        smooth=(),
        colors=dict(flint=(0.24, 0.25, 0.28), chip=(0.30, 0.30, 0.32)),
    ),
    gem=dict(
        label="紫晶", build=build_gem, yaw=0.0,
        outline=dict(base=0.0050, crystal=0.0030),
        smooth=("base",),
        colors=dict(base=(0.34, 0.32, 0.29),
                    crystal=_glow((0.48, 0.28, 0.80), 0.7, rough=0.25)),
    ),
    carrot=dict(
        label="胡萝卜", build=build_carrot, yaw=110.0,
        outline=dict(root=0.0050, leaf=0.0025),
        smooth=("root",),
        colors=dict(root=(0.86, 0.50, 0.14), leaf=(0.38, 0.52, 0.24)),
    ),
    pumpkin=dict(
        label="南瓜", build=build_pumpkin, yaw=0.0,
        outline=dict(body=0.0060, stem=0.0030),
        smooth=(),
        colors=dict(body=(0.82, 0.43, 0.12), stem=(0.36, 0.30, 0.17)),
    ),
    axe=dict(
        label="石斧", build=build_axe, yaw=110.0,
        outline=dict(handle=0.0040, head=0.0045, bind=0.0035),
        smooth=("handle", "bind"),
        colors=dict(handle=(0.42, 0.30, 0.18), head=(0.28, 0.28, 0.30),
                    bind=(0.25, 0.18, 0.12)),
    ),
    torch=dict(
        label="火把", build=build_torch, yaw=110.0,
        outline=dict(stick=0.0040, wrap=0.0040, flame=0.0015, core=0.0),
        smooth=("stick", "wrap"),
        colors=dict(stick=(0.40, 0.28, 0.16), wrap=(0.30, 0.20, 0.12),
                    flame=_glow((0.92, 0.42, 0.08), 1.35, rough=0.4),
                    core=_glow((1.00, 0.72, 0.25), 1.5, rough=0.4)),
    ),
    bread=dict(
        label="面包", build=build_bread, yaw=110.0,
        outline=dict(loaf=0.0060, score=0.0015),
        smooth=("loaf",),
        colors=dict(loaf=(0.78, 0.54, 0.26), score=(0.30, 0.16, 0.06)),
    ),
    rope=dict(
        label="绳子", build=build_rope, yaw=0.0,
        outline=dict(rope=0.0035),
        smooth=("rope",),
        colors=dict(rope=(0.68, 0.54, 0.32)),
    ),
)


# ================================================================ 材质 / 构建流程

def build_materials(key):
    v = VARIANTS[key]
    M = {}
    for part, spec in v["colors"].items():
        name = f"IT_{key}_{part}"
        if isinstance(spec, dict):
            M[part] = gg.make_mat(name, spec["color"], spec.get("rough", 0.85),
                                  emission=spec.get("emission"),
                                  emission_strength=spec.get("strength", 1.0))
        else:
            M[part] = gg.make_mat(name, spec, 0.85)
    outline = gg.make_mat("IT_Outline", (0.02, 0.02, 0.02, 1.0), rough=1.0,
                          emission=(0.02, 0.02, 0.02, 1.0),
                          emission_strength=1.0)
    outline.use_backface_culling = True
    M["outline"] = outline
    return M


def _yaw_objs(objs, deg):
    """把整件道具绕 Z 转到合适朝向（直接改数据顶点）。"""
    if not deg:
        return
    m = Matrix.Rotation(math.radians(deg), 3, 'Z')
    for obj in objs:
        me = obj.data
        co = [tuple(m @ v.co) for v in me.vertices]
        for i, vtx in enumerate(me.vertices):
            vtx.co = co[i]
        me.update()


def build_one(key, seed, off=(0.0, 0.0)):
    """构建单件道具，返回描边后的对象列表。"""
    v = VARIANTS[key]
    rng = random.Random(seed)
    M = build_materials(key)
    mesh = gg.MeshBatch()
    v["build"](rng, mesh, M)
    objs = mesh.flush()

    _yaw_objs(objs, v.get("yaw", 0.0))

    for obj in objs:
        name = obj.data.materials[0].name if obj.data.materials else ""
        part = name[len(f"IT_{key}_"):] if name.startswith(f"IT_{key}_") else name
        w = v["outline"].get(part, 0.0)
        if w > 0.0:
            gg.add_inverted_hull(obj, M["outline"], w)
        if part in v.get("smooth", ()):
            for poly in obj.data.polygons:          # 只平滑基础面（描边壳保持硬边）
                if poly.material_index == 0:
                    poly.use_smooth = True
        obj.location.x += off[0]
        obj.location.y += off[1]
    return objs


def measure_all(objs):
    minx = miny = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in objs:
        if obj.type != "MESH":
            continue
        obj.data.update()
        n_vert += len(obj.data.vertices)
        off = obj.location
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x + off.x); maxx = max(maxx, co.x + off.x)
            miny = min(miny, co.y + off.y); maxy = max(maxy, co.y + off.y)
            maxz = max(maxz, co.z + off.z)
    span = max(maxx - minx, maxy - miny)
    return maxz, max(minx, miny), span, n_vert


def setup_preview(maxz, span):
    """相机灯光 + 曝光下调到不溢出 —— 预览用 Standard 色彩变换还原真实固有色。"""
    gh.setup_camera_lights(maxz, span)
    sc = bpy.context.scene
    try:
        sc.view_settings.view_transform = "Standard"
    except Exception:
        pass
    w = sc.world
    if w and w.use_nodes:
        bg = w.node_tree.nodes.get("Background")
        if bg:
            bg.inputs[1].default_value = 0.55
    for obj in sc.objects:
        if obj.type != "LIGHT":
            continue
        if obj.name.endswith("Sun"):
            obj.data.energy = 3.0
        elif obj.name.endswith("Fill"):
            obj.data.energy = 1.0


def run_item(key, seed, render_path=None, export_path=None):
    t0 = time.time()
    v = VARIANTS[key]
    gg.clear_scene()
    objs = build_one(key, seed)
    maxz, _, span, n_vert = measure_all(objs)
    print(f"[game_item] variant={key}({v['label']}) seed={seed} "
          f"verts={n_vert} h={maxz:.3f}m span={span:.3f}m")

    if render_path:
        gh.add_ground_disc(max(span * 0.9, 0.5) + 4.0)
        setup_preview(maxz, span)
        gg.render_preview(render_path, res=(720, 720))
        print(f"[game_item] rendered {render_path}")

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "ground" in obj.name.lower():
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)),
                    exist_ok=True)
        bpy.ops.export_scene.gltf(filepath=export_path, export_format="GLB",
                                  export_apply=True, use_selection=False)
        print(f"[game_item] exported {export_path}")

    print(f"[game_item] done in {time.time() - t0:.1f}s")
    return dict(variant=key, seed=seed, h=round(maxz, 3),
                span=round(span, 3), verts=n_vert)


def run_lineup(render_path, seed=1, spacing=0.42):
    """两排陈列全部道具（整体审阅用）。"""
    keys = list(VARIANTS.keys())
    gg.clear_scene()
    objs = []
    half = (len(keys) + 1) // 2
    for k, key in enumerate(keys):
        row, col = divmod(k, half)
        off = ((col - (half - 1) / 2.0) * spacing,
               (row - 0.5) * spacing * 2.6)
        objs += build_one(key, seed + k * 101, off=off)
    maxz, _, span, n_vert = measure_all(objs)
    print(f"[game_item] LINEUP items={len(keys)} verts={n_vert} "
          f"h={maxz:.3f}m span={span:.3f}m")
    if render_path:
        gh.add_ground_disc(max(span * 0.7, 1.0) + 3.0)
        setup_preview(maxz, span)
        gg.render_preview(render_path, res=(1400, 760))
        print(f"[game_item] rendered {render_path}")


# ================================================================ CLI

def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed = 1
    variant = None
    do_all = False
    render_path = export_path = lineup_path = outdir = None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--all":
            do_all = True; i += 1
        elif arg == "--lineup" and i + 1 < len(argv):
            lineup_path = argv[i + 1]; i += 2
        elif arg == "--variant" and i + 1 < len(argv):
            variant = argv[i + 1]; i += 2
            if variant not in VARIANTS:
                print(f"[game_item] unknown --variant {variant!r}; "
                      f"legal variants = {sorted(VARIANTS)}", file=sys.stderr)
                raise SystemExit(64)
        elif arg == "--render" and i + 1 < len(argv):
            render_path = argv[i + 1]; i += 2
        elif arg == "--export" and i + 1 < len(argv):
            export_path = argv[i + 1]; i += 2
        elif arg == "--outdir" and i + 1 < len(argv):
            outdir = argv[i + 1]; i += 2
        elif arg == "--seed" and i + 1 < len(argv):
            seed = int(argv[i + 1]); i += 2
        else:
            seed = int(arg); i += 1

    if outdir is None:
        outdir = os.path.normpath(os.path.join(_HERE, "..", "previews"))

    if lineup_path:
        run_lineup(lineup_path, seed=seed)
    elif do_all:
        keys = list(VARIANTS.keys())
        if variant and variant in VARIANTS:
            keys = [variant]
        results = []
        for k, key in enumerate(keys):
            results.append(run_item(
                key, seed + k * 101,
                render_path=os.path.join(outdir, f"item_{key}.png")))
        print("\n[game_item] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<6} seed={r['seed']:<5} "
                  f"h={r['h']}m span={r['span']}m verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "fish"
        run_item(variant, seed, render_path=render_path,
                 export_path=export_path)


if __name__ == "__main__":
    main()
