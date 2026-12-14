"""大面积装饰草地生成器 — 异世界风 · 饥荒描边风 · 纯 bpy 管线。

在 game_grass.py 的小草簇管线上扩展：以「密度噪声 + 径向软边 + 轮廓抖动」
在半径 ~2.2m 的圆形区域内成片播撒草叶，多草种混生（细叶/宽叶/高挑/贴地/垂枝
五类形态按权重随簇抽取），并按生物群系点缀穗头 / 小花 / 发光珠 / 紫晶，
形成可大面积铺陈的装饰性草地。

5 个配色变体与草簇、小树配套：

    verdant  苍翠草地     ember    焰秋草地     glowmoon 蓝月草地
    amethyst 紫晶草地     blossom  绯花草地

运行
====
    blender --background --factory-startup --python game_meadow.py -- --all [--seed 1] [--outdir DIR]
    blender --background --factory-startup --python game_meadow.py -- --variant glowmoon 7 --render out.png --export out.glb
"""

import copy
import importlib.util
import math
import os
import random
import sys
import time

import bpy
from mathutils import Matrix, Vector, noise

# ---- 导入同目录草管线的共享设施（MeshBatch/叶片/描边/渲染/材质）
_HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location(
    "game_grass", os.path.join(_HERE, "game_grass.py"))
gg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gg)

# ================================================================ 基础参数

BASE_PARAMS = dict(
    radius=2.2,               # 草地半径（米）
    cluster_step=0.125,       # 播撒网格步距（米），越小越密
    fill=0.88,                # 网格点接受率上限
    density_scale=1.55,       # 密度场噪声频率（团簇 / 空地）
    density_lo=0.52,          # 密度场下限（0 全空、1 全满）
    edge_soft=0.32,           # 半径最后 32% 环带软化渐隐（避免硬边圆盘）
    radius_wobble=0.22,       # 外轮廓噪声不规则度
    bush_ratio=0.72,          # 连片灌木枝占比（0.85→0.72：留 28% 竖向草簇破开草毯）
    bush_h=(0.16, 0.32),      # 灌木短枝高度范围（米）
    nodes_n=(3, 5),           # 每根短枝节点数（每节点对生两叶）
    leaf_l=(0.065, 0.110),    # 灌木小叶长度（米）
    tall_p=0.12,              # 高挑单茎占比（×1.7~2.2 高度，草毯里的竖向线条）
    blades_scale=1.0,         # 叶片总数缩放
    base_sink=0.03,           # 叶基下沉埋地（米）
    noise_amp=0.014,          # 叶中线几何噪声幅度（米）
    noise_scale=9.0,          # 几何噪声频率
    color_noise_amp=0.20,     # 顶点色色彩噪声：亮度扰动幅度（大对比）
    color_noise_scale=7.0,    # 色彩噪声频率（低频 → 成片色块）
    color_jitter=0.10,        # 单叶基础色调抖动
    blade2_p=0.34,            # 次色叶比例
    patch_p=0.30,             # 簇级色块概率（整簇偏 blade2 / accent → 高对比色斑）
    outline_blade=0.0028,     # 叶片描边宽度（米）
    outline_deco=0.0035,      # 花/穗描边宽度（米）
)

# 草种形态库：同一片草地按权重混生，制造丰富多样性
SPECIES = [
    dict(key="fine",  weight=3.0, n=(3, 5),  h=(0.55, 0.88), width=0.0115,
         bend=0.16, droop=0.10, sway=0.06, twist=0.95, tilt=(0.10, 0.60),
         spread=0.042),
    dict(key="broad", weight=2.4, n=(3, 5),  h=(0.40, 0.64), width=0.0190,
         bend=0.24, droop=0.14, sway=0.05, twist=0.55, tilt=(0.14, 0.72),
         spread=0.048),
    dict(key="tall",  weight=2.2, n=(2, 4),  h=(0.78, 1.10), width=0.0135,
         bend=0.13, droop=0.26, sway=0.10, twist=1.20, tilt=(0.06, 0.46),
         spread=0.040),
    dict(key="short", weight=3.6, n=(5, 9),  h=(0.26, 0.46), width=0.0170,
         bend=0.20, droop=0.10, sway=0.05, twist=0.60, tilt=(0.22, 0.95),
         spread=0.058),
    dict(key="sway",  weight=1.6, n=(2, 4),  h=(0.50, 0.82), width=0.0120,
         bend=0.34, droop=0.22, sway=0.13, twist=1.50, tilt=(0.16, 0.82),
         spread=0.045),
]

WILDFLOWER = dict(petal=(0.92, 0.60, 0.70), center=(0.96, 0.84, 0.46), n=3)

# ================================================================ 变体（配色取自草簇，保证与树/草配套）
# blade2/accent 覆写：拉开与 blade 本色的明度/色相差距，形成高对比双色调

VARIANTS = dict(
    verdant=dict(label="苍翠草地", src="verdant", accent_p=0.12,
                 blade2=(0.58, 0.58, 0.22), accent=(0.62, 0.50, 0.18),
                 seed_color=(0.60, 0.58, 0.28), tilt_bias=0.00,
                 h_scale=1.00, w_scale=1.00, sway_scale=1.00,
                 droop_scale=1.00, bend_scale=1.00,
                 decor=dict(seed=0.12, flower=0.02)),
    ember=dict(label="焰秋草地", src="ember", accent_p=0.26,
               blade2=(0.86, 0.62, 0.22), accent=(0.80, 0.26, 0.10),
               seed_color=(0.88, 0.66, 0.24), tilt_bias=0.12,
               h_scale=0.95, w_scale=1.05, sway_scale=1.35,
               droop_scale=1.25, bend_scale=1.15,
               decor=dict(seed=0.24)),
    glowmoon=dict(label="蓝月草地", src="glowmoon", accent_p=0.06,
                  blade2=(0.26, 0.56, 0.60), accent=(0.40, 0.68, 0.68),
                  seed_color=(0.42, 0.62, 0.62), tilt_bias=-0.08,
                  h_scale=1.30, w_scale=0.92, sway_scale=0.80,
                  droop_scale=0.80, bend_scale=1.00,
                  decor=dict(seed=0.08, glow=0.07)),
    amethyst=dict(label="紫晶草地", src="amethyst", accent_p=0.16,
                  blade2=(0.44, 0.50, 0.46), accent=(0.52, 0.38, 0.66),
                  seed_color=(0.52, 0.46, 0.62), tilt_bias=0.10,
                  h_scale=0.78, w_scale=1.15, sway_scale=0.90,
                  droop_scale=0.90, bend_scale=1.00,
                  decor=dict(seed=0.06, crystal=0.08)),
    blossom=dict(label="绯花草地", src="blossom", accent_p=0.10,
                 blade2=(0.52, 0.58, 0.26), accent=(0.60, 0.46, 0.18),
                 seed_color=(0.78, 0.60, 0.38), tilt_bias=0.02,
                 h_scale=1.00, w_scale=1.10, sway_scale=1.00,
                 droop_scale=1.00, bend_scale=1.00,
                 decor=dict(seed=0.05, flower=0.12)),
)

PARAMS = BASE_PARAMS

# ================================================================ 穗头 / 点缀

_SEED_BALL = gg.sphere_geo(lat=2, lon=5)


def add_seed_head(mesh, mat, loc, rng):
    """穗头：沿短轴上行的 3~5 枚小卵球，越往上越收细 → 草籽 / 麦穗感。"""
    n = rng.randint(3, 5)
    axis = rng.uniform(0.0, 6.283)
    lean = rng.uniform(0.0, 0.30)
    s0 = rng.uniform(0.019, 0.028)
    for k in range(n):
        t = k / (n - 1)
        rr = s0 * (1.0 - 0.42 * t) * rng.uniform(0.85, 1.10)
        p = (loc[0] + math.cos(axis) * lean * t,
             loc[1] + math.sin(axis) * lean * t,
             loc[2] + t * s0 * 3.0)
        mesh.add(mat, _SEED_BALL[0], _SEED_BALL[1], loc=p,
                 scale=(rr, rr, rr * 1.28),
                 rz=axis + t * 2.4 + rng.uniform(-0.3, 0.3))


def add_decor(rng, mats, mesh, hosts, pos, cfg, allow_seed=True):
    """簇内点缀：穗头 / 发光珠 / 小花 / 紫晶（各按概率独立触发）。"""
    dec = cfg.get("decor", {})
    if allow_seed and "seed" in dec and hosts and rng.random() < dec["seed"]:
        _u, tip = rng.choice(hosts)
        add_seed_head(mesh, mats["seed"], tip, rng)
    if "glow" in dec and hosts and rng.random() < dec["glow"]:
        _u, tip = rng.choice(hosts)
        gg.add_glow_bead(mesh, mats, tip, rng)
    if "flower" in dec and hosts and rng.random() < dec["flower"]:
        upper, tip = rng.choice(hosts)
        tt = rng.uniform(0.0, 1.0)
        loc = (upper[0] + (tip[0] - upper[0]) * tt,
               upper[1] + (tip[1] - upper[1]) * tt,
               upper[2] + (tip[2] - upper[2]) * tt + 0.02)
        gg.add_flower(mesh, mats, loc, rng)
    if "crystal" in dec and rng.random() < dec["crystal"]:
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.0, 0.10)
        gg.add_crystal_cluster(mesh, mats,
                               (pos[0] + math.cos(a) * d,
                                pos[1] + math.sin(a) * d, 0.02), rng)


# ================================================================ 材质

def build_materials(v, cfg):
    mats = gg.build_materials(v)
    seed = gg.make_mat("GC_Seed", cfg["seed_color"], 0.8)
    gg._add_vcol_mul(seed)      # 穗头同样走顶点色色彩噪声
    mats["seed"] = seed
    return mats


# ================================================================ 连片灌木短枝

_LEAF_FACES = [(0, 1, 2), (0, 2, 3)]


def leaf_geo(l, w, curl):
    """灌木小叶：微弓的菱形叶片（4 顶点 2 三角形，无折脊避免描边撕裂）。"""
    return ([(0.0, 0.0, 0.0),
             (-w, curl, l * 0.45),
             (0.0, curl * 1.8, l),
             (w, curl, l * 0.45)], _LEAF_FACES)


def stem_geo(pts, r0, r1, sides=5):
    """两段细茎（灌木短枝主干），法线朝外含端盖。"""
    verts, faces = [], []
    n = len(pts)
    for i, pt in enumerate(pts):
        r = r0 + (r1 - r0) * i / (n - 1)
        for j in range(sides):
            a = 2.0 * math.pi * j / sides
            verts.append((pt[0] + math.cos(a) * r,
                          pt[1] + math.sin(a) * r, pt[2]))
    for i in range(n - 1):
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i * sides + j2,
                          (i + 1) * sides + j2, (i + 1) * sides + j))
    c0 = len(verts)
    verts.append(pts[0])
    for j in range(sides):
        faces.append((c0, (j + 1) % sides, j))
    c1 = len(verts)
    verts.append(pts[-1])
    rb = (n - 1) * sides
    for j in range(sides):
        faces.append((c1, rb + j, rb + (j + 1) % sides))
    return verts, faces


def _patch_probs(rng, mats, p, accent_chance=0.30):
    """簇级色块：整株偏向 blade2 / accent 的概率组（高对比色斑关键）。"""
    if rng.random() >= p.get("patch_p", 0.0):
        return p
    cp = dict(p)
    if "accent" in mats and rng.random() < accent_chance:
        cp["accent_p"], cp["blade2_p"] = 0.55, 0.30
    else:
        cp["accent_p"], cp["blade2_p"] = 0.0, 0.80
    return cp


def add_sprig(rng, mats, mesh, pos, p, cfg):
    """连片灌木短枝：沿微倾主轴【互生】小叶，相邻枝交叠连成灌冠。

    结构改法：叶序从"每节对生两枚等大叶"改为"左右交替互生 + 隔节复叶"——
    相邻节叶片左右错开、叶长逐节递减、叶柄节点有高差，
    10m 内能读出茎节与互生叶序，而不是一圈对称纸片。
    较高枝补一根细茎防止叶隙露悬浮；枝顶可作为花/光珠挂点。
    """
    h = rng.uniform(*p["bush_h"]) * (0.85 + 0.30 * cfg["h_scale"])
    if rng.random() < p.get("tall_p", 0.0):
        h *= rng.uniform(1.7, 2.2)        # 少量高挑单茎：让草毯有竖向线条
    lean_a = rng.uniform(0.0, 6.283)
    lean = rng.uniform(0.0, 0.35)
    n = rng.randint(*p["nodes_n"])
    cp = _patch_probs(rng, mats, p, accent_chance=0.22)

    top = None
    spin = lean_a + rng.uniform(-0.4, 0.4)
    cl_step = rng.uniform(2.1, 2.7)       # 互生螺旋节间角（≈120~155°）
    for k in range(n):
        t = (k + rng.uniform(0.4, 1.0)) / n
        z = h * t
        spin += cl_step + rng.uniform(-0.25, 0.25)
        ll = rng.uniform(*p["leaf_l"]) * (1.20 - 0.55 * t)      # 顶叶渐小
        cx = pos[0] + math.cos(lean_a) * lean * z
        cy = pos[1] + math.sin(lean_a) * lean * z
        # 互生：每节 1 枚主叶；55% 的节在对侧再抽 1 枚更小副叶（略高 6% 蔓）
        n_leaf = 1 if rng.random() < 0.45 else 2
        for j in range(n_leaf):
            la = spin + (0.0 if j == 0 else math.pi + rng.uniform(-0.3, 0.3))
            lj = ll * (1.0 if j == 0 else rng.uniform(0.60, 0.78))
            wj = lj * rng.uniform(0.42, 0.58)
            tilt = rng.uniform(0.70, 1.45)                      # 近平展外扬
            v0, f0 = leaf_geo(lj, wj, lj * rng.uniform(0.08, 0.20))
            v0 = gg.transform_points(v0, tilt, la)
            zj = z + (0.0 if j == 0 else h * 0.06)
            v0 = [(x + cx, y + cy, zz + zj) for x, y, zz in v0]
            mesh.add(gg._pick_blade_mat(rng, mats, cp), v0, f0,
                     colors=gg.blade_colors(v0, rng, p))
        top = (cx, cy, z)

    # 较高短枝补细茎（矮枝叶团自遮，无需茎）
    if h > 0.19:
        pts = [(pos[0], pos[1], -p["base_sink"]),
               (pos[0] + math.cos(lean_a) * lean * h * 0.5,
                pos[1] + math.sin(lean_a) * lean * h * 0.5, h * 0.5),
               top]
        mesh.add(mats["blade"], *stem_geo(pts, 0.0042, 0.0024),
                 colors=None)

    hosts = [(top, (top[0], top[1], top[2] + 0.03))]
    add_decor(rng, mats, mesh, hosts, pos, cfg, allow_seed=False)
    return 1


# ================================================================ 草簇（穿插点缀用，高挑草种）

GRASS_KEYS = ("fine", "tall", "sway")     # 穿插草只用高挑/纤细/垂枝，与低灌形成层次

def blade_params(sp, cfg, p):
    """单叶运行参数：草种形态 × 变体风格系数 + 噪声/色彩噪声键。"""
    return dict(
        segs=sp.get("segs", 7),
        bend=sp["bend"] * cfg["bend_scale"],
        droop=sp["droop"] * cfg["droop_scale"],
        sway=sp["sway"] * cfg["sway_scale"],
        twist=sp["twist"],
        noise_amp=p["noise_amp"], noise_scale=p["noise_scale"],
        color_noise_amp=p["color_noise_amp"],
        color_noise_scale=p["color_noise_scale"],
        color_jitter=p["color_jitter"],
    )


def add_cluster(rng, mats, mesh, pos, sp, p, cfg):
    """播撒一个小草簇：n 片叶绕簇心旋转外倾，收集内层直叶尖作点缀挂点。"""
    n = max(1, int(round(rng.randint(*sp["n"]) * p["blades_scale"])))
    t0, t1 = sp["tilt"]
    hosts = []
    cp = _patch_probs(rng, mats, p)
    for i in range(n):
        ang = 2.0 * math.pi * i / n + rng.uniform(-0.30, 0.30)
        layer = rng.random() ** 1.2
        tilt = t0 + (t1 - t0) * layer ** 1.4 + cfg["tilt_bias"] \
            + rng.uniform(-0.06, 0.06)
        tilt = min(max(tilt, 0.04), 1.15)
        h = (rng.uniform(*sp["h"]) * cfg["h_scale"] * (1.0 - 0.30 * layer)
             * rng.uniform(0.85, 1.15))
        w = sp["width"] * cfg["w_scale"] * rng.uniform(0.80, 1.25)

        bp = blade_params(sp, cfg, p)
        verts, faces, path = gg.blade_geometry(rng, h, w, bp)
        verts = gg.transform_points(verts, tilt, ang)

        ba = ang + rng.uniform(-0.7, 0.7)
        bd = rng.random() * sp["spread"]
        base = (pos[0] + math.cos(ba) * bd, pos[1] + math.sin(ba) * bd,
                -rng.random() * p["base_sink"])
        verts = [(x + base[0], y + base[1], z + base[2])
                 for x, y, z in verts]
        mesh.add(gg._pick_blade_mat(rng, mats, cp), verts, faces,
                 colors=gg.blade_colors(verts, rng, bp))

        if layer < 0.5 and h > 0.45 and tilt < 0.70:
            up = gg.transform_points([path[0.82]], tilt, ang)[0]
            tp = gg.transform_points([path[1.0]], tilt, ang)[0]
            hosts.append(((up[0] + base[0], up[1] + base[1], up[2] + base[2]),
                          (tp[0] + base[0], tp[1] + base[1], tp[2] + base[2])))

    add_decor(rng, mats, mesh, hosts, pos, cfg)
    return n


def scatter(rng, mats, mesh, p, cfg):
    """密度噪声 + 软边成片播撒：主体为连片灌木短枝，穿插独立草簇。"""
    R = p["radius"]
    step = p["cluster_step"]
    off_d = Vector((rng.uniform(0, 64), rng.uniform(0, 64), rng.uniform(0, 64)))
    off_r = Vector((rng.uniform(0, 64), rng.uniform(0, 64), rng.uniform(0, 64)))

    grass_species = [sp for sp in SPECIES if sp["key"] in GRASS_KEYS]
    cum, acc = [], 0.0
    for sp in grass_species:
        acc += sp["weight"]
        cum.append((sp, acc))
    total_w = acc

    ng = int((R * (1.0 + p["radius_wobble"]) + step) / step) + 1
    sprigs = clusters = blades = 0
    for gx in range(-ng, ng + 1):
        for gy in range(-ng, ng + 1):
            x = gx * step + rng.uniform(-0.5 * step, 0.5 * step)
            y = gy * step + rng.uniform(-0.5 * step, 0.5 * step)
            r = math.hypot(x, y)
            ang = math.atan2(y, x)
            wob = noise.noise_vector(
                Vector((math.cos(ang) * 2.3, math.sin(ang) * 2.3, 0.0))
                + off_r).x
            Rl = R * (1.0 + p["radius_wobble"] * wob)
            if r > Rl:
                continue
            dn = noise.noise_vector(Vector((x, y, 0.0)) * p["density_scale"]
                                    + off_d).x * 0.5 + 0.5
            dens = p["density_lo"] + (1.0 - p["density_lo"]) * dn
            edge = 1.0
            e0 = Rl * (1.0 - p["edge_soft"])
            if r > e0 and Rl > e0:
                edge = max(0.0, 1.0 - (r - e0) / (Rl - e0)) ** 1.5
            if rng.random() > p["fill"] * dens * edge:
                continue

            if rng.random() < p["bush_ratio"]:
                sprigs += add_sprig(rng, mats, mesh, (x, y), p, cfg)
            else:
                t = rng.random() * total_w
                sp = grass_species[-1]
                for cand, cw in cum:
                    if t <= cw:
                        sp = cand
                        break
                blades += add_cluster(rng, mats, mesh, (x, y), sp, p, cfg)
                clusters += 1
    return dict(sprigs=sprigs, clusters=clusters, blades=blades)


# ================================================================ 预览相机

def setup_cam(bbox_z, span):
    """草地是平铺地毯，相机比草簇更高更俯视，便于看清覆盖率与多样性。"""
    gg.setup_camera_lights(bbox_z, span)
    # 降日光强度防止大面积浅色洗白，让色彩对比在预览中可读
    sun = bpy.data.objects.get("GC_Sun")
    if sun:
        sun.data.energy = 2.4
    fill = bpy.data.objects.get("GC_Fill")
    if fill:
        fill.data.energy = 0.9
    # 预览用中高对比色调映射 + 微降曝光，直接提升色彩清晰度（不影响导出资产）
    sc = bpy.context.scene
    try:
        sc.view_settings.look = "AgX - Medium High Contrast"
    except Exception:
        pass
    sc.view_settings.exposure = -0.3
    cam = bpy.context.scene.camera
    dist = max(span, bbox_z) * 1.55 + 0.6
    a = math.radians(36.0)
    cam.location = (math.cos(a) * dist, math.sin(a) * dist,
                    bbox_z * 0.85 + span * 0.12 + 0.25)
    target = Vector((0.0, 0.0, bbox_z * 0.25))
    cam.rotation_euler = (target - cam.location).to_track_quat(
        '-Z', 'Y').to_euler()


# ================================================================ 主流程

def build_meadow(seed, variant_key, render_path=None, export_path=None,
                 radius=None):
    """生成一片装饰草地。返回统计 dict。"""
    global PARAMS
    cfg = VARIANTS[variant_key]
    src = gg.VARIANTS[cfg["src"]]
    # 只取配色三色 + 按点缀需要取发光/晶簇/花定义；blade2/accent 可被变体覆写
    v = {k: src[k] for k in ("blade", "blade2", "accent")}
    v["blade2"] = cfg.get("blade2", src["blade2"])
    v["accent"] = cfg.get("accent", src["accent"])
    v["label"] = cfg["label"]
    v["accent_p"] = cfg["accent_p"]
    v["blade2_p"] = BASE_PARAMS["blade2_p"]
    dec = cfg.get("decor", {})
    if dec.get("glow"):
        v["glow"] = src["glow"]
    if dec.get("crystal"):
        v["crystals"] = src["crystals"]
    if dec.get("flower"):
        v["flowers"] = src.get("flowers", WILDFLOWER)

    p = copy.deepcopy(BASE_PARAMS)
    if radius:
        p["radius"] = radius
    p["accent_p"] = cfg["accent_p"]
    PARAMS = p

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[game_meadow] variant={variant_key}({cfg['label']}) "
          f"seed={seed} radius={p['radius']}")

    gg.clear_scene()
    mats = build_materials(v, cfg)
    mesh = gg.MeshBatch()
    st = scatter(rng, mats, mesh, p, cfg)

    for obj in mesh.flush():
        name = obj.data.materials[0].name if obj.data.materials else ""
        if name in ("GC_Blade", "GC_Blade2", "GC_Accent", "GC_Seed"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_blade"])
        elif name in ("GC_FlowerP", "GC_FlowerC"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_deco"])

    minx = miny = minz = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or "GC_Ground" in obj.name:
            continue
        obj.data.update()
        n_vert += len(obj.data.vertices)
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x); maxx = max(maxx, co.x)
            miny = min(miny, co.y); maxy = max(maxy, co.y)
            minz = min(minz, co.z); maxz = max(maxz, co.z)

    span = max(maxx - minx, maxy - miny)
    print(f"[game_meadow] sprigs={st['sprigs']} clusters={st['clusters']} "
          f"blades={st['blades']} verts={n_vert} "
          f"size: h={maxz:.2f}m span={span:.2f}m")

    if render_path:
        gg.add_ground(mats, mesh, span * 0.8 + 3.0)
        ground_objs = [o for o in mesh.flush() if "GC_Ground" in o.name]
        setup_cam(maxz, span)
        gg.render_preview(render_path, res=(760, 640))
        print(f"[game_meadow] rendered {render_path}")
        for obj in ground_objs:
            bpy.data.objects.remove(obj, do_unlink=True)

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "GC_Ground" in obj.name:
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)), exist_ok=True)
        gg.flatten_vcol_for_export()
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[game_meadow] exported {export_path}")

    print(f"[game_meadow] done in {time.time() - t0:.1f}s")
    return dict(variant=variant_key, seed=seed, h=round(maxz, 2),
                span=round(span, 2), verts=n_vert, sprigs=st["sprigs"],
                clusters=st["clusters"], blades=st["blades"])


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed = 1
    variant = None
    do_all = False
    render_path = None
    export_path = None
    outdir = None
    radius = None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--all":
            do_all = True
            i += 1
        elif arg == "--variant" and i + 1 < len(argv):
            variant = argv[i + 1]
            if variant not in VARIANTS:
                print(f"[game_meadow] unknown --variant {variant!r}; "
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
        elif arg == "--radius" and i + 1 < len(argv):
            radius = float(argv[i + 1])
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
            results.append(build_meadow(
                seed + k * 101, key,
                render_path=os.path.join(outdir, f"meadow_{key}.png"),
                radius=radius))
        print("\n[game_meadow] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<6} "
                  f"seed={r['seed']:<5} h={r['h']}m span={r['span']}m "
                  f"sprigs={r['sprigs']} clusters={r['clusters']} "
                  f"verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "verdant"
        build_meadow(seed, variant, render_path=render_path,
                     export_path=export_path, radius=radius)


if __name__ == "__main__":
    main()
