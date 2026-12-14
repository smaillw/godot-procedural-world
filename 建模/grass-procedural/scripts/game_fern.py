"""蕨类 / 阔叶地被生成器 — 异世界风 · 饥荒描边风 · 纯 bpy 管线。

贴地生长的林下地被：蕨株（羽状复叶）+ 阔叶株混生一簇，树荫下成片
铺陈破开绿毯。0.3~0.6m 高，簇径 1.0~1.4m。5 变体与草 / 树配套：

    verdant 苍翠蕨丛   ember 焰秋蕨丛   glowmoon 蓝月蕨丛
    amethyst 紫晶蕨丛   blossom 绯花蕨丛

运行
====
    blender --background --factory-startup --python game_fern.py -- --all [--seed 1]
    blender --background --factory-startup --python game_fern.py -- --variant glowmoon 7 --export out.glb
"""

import copy
import importlib.util
import math
import os
import random
import sys
import time

import bpy
from mathutils import Vector

# ---- 共享设施：草管线 + 灌木几何（leaf_geo2 / stem_geo）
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
    plant_n=(6, 9),           # 每簇株数（蕨 + 阔叶混生）
    fern_ratio=0.68,          # 蕨株占比（其余阔叶）
    fern_l=(0.45, 0.70),      # 蕨羽状复叶长（飘逸拉长）
    fern_pairs=(7, 11),       # 每根复叶羽片对数（多对小羽片 = 羽毛状）
    broad_l=(0.13, 0.20),     # 阔叶长
    spread=(0.16, 0.46),      # 株心散布半径
    base_sink=0.02,
    color_noise_amp=0.15,
    color_noise_scale=9.0,
    color_jitter=0.09,
    blade2_p=0.24,
    outline_fern=0.0030,      # 羽片描边（小叶细边）
    outline_broad=0.0075,     # 阔叶描边
    outline_bark=0.0035,      # 轴 / 柄描边
    outline_deco=0.0045,
)

VARIANTS = dict(
    verdant=dict(label="苍翠蕨丛", src="verdant"),
    ember=dict(label="焰秋蕨丛", src="ember"),
    glowmoon=dict(label="蓝月蕨丛", src="glowmoon", glow_n=(2, 4)),
    amethyst=dict(label="紫晶蕨丛", src="amethyst", crystal_n=(1, 3)),
    blossom=dict(label="绯花蕨丛", src="blossom", flower_n=(2, 5)),
)

# ================================================================ 蕨株

def _axis_pts(base, a, tilt, length, droop, n=6, curl=0.0):
    """羽状复叶轴（叶轴 rachis）：沿长度连续弯曲，末端下弯。

    结构改法：不再是「直线 + 末端 t³ 下垂」，而是逐段按渐变俯仰角
    tilt+curl·t² 积分推进 —— 叶轴整体是一段圆弧（先扬后压），
    10m 内能读出蕨叶"弓背"而不是一根斜竿。
    """
    seg = length / (n - 1)
    pts = [base]
    prev = base
    for i in range(1, n):
        t = i / (n - 1)
        th = tilt + curl * t * t
        d = (math.sin(th) * math.cos(a), math.sin(th) * math.sin(a),
             math.cos(th))
        prev = (prev[0] + d[0] * seg,
                prev[1] + d[1] * seg,
                prev[2] + d[2] * seg - droop * length * t ** 3 / (n - 1) * 3.0)
        pts.append(prev)
    return pts


def _lerp_pts(pts, t):
    seg = t * (len(pts) - 1)
    i = min(int(seg), len(pts) - 2)
    f = seg - i
    return tuple(pts[i][k] + (pts[i + 1][k] - pts[i][k]) * f for k in range(3))


def add_fern_leaf(rng, mats, mesh, base, p, length, a, tilt):
    """一根羽状复叶：弯曲叶轴 + 两侧披针羽片 + 顶小叶。

    结构改法：
    ① 叶轴按渐变俯仰角积分（弓背），叶柄基部粗、梢部细（taper_stem）；
    ② 羽片长度【基部长、向梢部递减】（真蕨轮廓：三角羽状），
       替代旧的"中间最长两端短"的梭形；
    ③ 羽片从叶轴向斜上方抽出并向下弯（leaf_geo2 的 curl 参数），
       基部羽片更外展、梢部羽片更贴轴。
    """
    droop = rng.uniform(0.20, 0.38)
    curl = rng.uniform(0.25, 0.85)          # 叶轴沿长度的额外俯仰渐变
    pts = _axis_pts(base, a, tilt, length, droop, n=6, curl=curl)
    mesh.add(mats["bark"], *gs.taper_stem(
        pts, [0.0042, 0.0036, 0.0030, 0.0026, 0.0022, 0.0016], sides=4))
    hosts = [pts[-1]]
    n_pair = rng.randint(*p["fern_pairs"])
    for k in range(n_pair):
        t = 0.10 + 0.84 * k / max(n_pair - 1, 1)
        # 基部长、梢部短（三角羽状）；基部 12% 内快速起势
        env = (1.0 - 0.92 * t) ** 0.85 * min(1.0, (t + 0.10) / 0.20)
        pl = length * 0.26 * env + 0.010
        pos = _lerp_pts(pts, t)
        for side in (-1, 1):
            pa = a + side * rng.uniform(1.30, 1.58)
            # 基部羽片外展抬升大、梢部羽片贴轴（ptl 随 t 收敛）
            ptl = tilt * 0.60 + 0.42 * (1.0 - t) + rng.uniform(0.05, 0.20)
            v0, f0 = gs.leaf_geo2(pl, pl * rng.uniform(0.22, 0.30),
                                  pl * rng.uniform(0.16, 0.28),
                                  pl * rng.uniform(0.16, 0.28))
            v0 = gg.transform_points(v0, ptl, pa)
            v0 = [(v[0] + pos[0], v[1] + pos[1], v[2] + pos[2]) for v in v0]
            mesh.add(gs._pick_leaf_mat(rng, mats, p), v0, f0,
                     colors=gg.blade_colors(v0, rng, p))
    # 顶端小叶（沿轴方向，比末对羽片略长）
    tl = length * rng.uniform(0.10, 0.14)
    v0, f0 = gs.leaf_geo2(tl, tl * 0.26, tl * 0.18, tl * 0.18)
    v0 = gg.transform_points(v0, tilt * 0.55, a + rng.uniform(-0.3, 0.3))
    v0 = [(v[0] + pts[-1][0], v[1] + pts[-1][1], v[2] + pts[-1][2])
          for v in v0]
    mesh.add(gs._pick_leaf_mat(rng, mats, p), v0, f0,
             colors=gg.blade_colors(v0, rng, p))
    return hosts


def add_fern_plant(rng, mats, mesh, center, p):
    """一株蕨：5~8 根复叶从簇心放射外扬、末端下垂。返回叶端挂点。"""
    hosts = []
    n = rng.randint(5, 8)
    for k in range(n):
        a = 6.283 * k / n + rng.uniform(-0.35, 0.35)
        tilt = rng.uniform(0.55, 1.05)
        length = rng.uniform(*p["fern_l"])
        d = rng.uniform(0.0, 0.04)
        base = (center[0] + math.cos(a) * d,
                center[1] + math.sin(a) * d,
                center[2] - p["base_sink"])
        hosts += add_fern_leaf(rng, mats, mesh, base, p, length, a, tilt)
    return hosts


def add_broad_plant(rng, mats, mesh, center, p):
    """一株阔叶地被：短柄 + 细长卵叶从心放射平铺。返回叶上挂点。"""
    hosts = []
    n = rng.randint(5, 8)
    for k in range(n):
        a = 6.283 * k / n + rng.uniform(-0.4, 0.4)
        tilt = rng.uniform(0.95, 1.30)
        l = rng.uniform(*p["broad_l"])
        pl = rng.uniform(0.03, 0.07)
        root = (center[0] + math.cos(a) * pl,
                center[1] + math.sin(a) * pl, 0.02)
        mesh.add(mats["bark"], *gs.stem_geo(
            [(center[0], center[1], -p["base_sink"]), root],
            0.0045, 0.0025, sides=4))
        v0, f0 = gs.leaf_geo2(l, l * rng.uniform(0.32, 0.40),
                              l * rng.uniform(0.12, 0.24),
                              l * rng.uniform(0.12, 0.24))
        v0 = gg.transform_points(v0, tilt, a + rng.uniform(-0.3, 0.3))
        v0 = [(v[0] + root[0], v[1] + root[1], v[2] + root[2]) for v in v0]
        mesh.add(_pick_broad_mat(rng, mats, p), v0, f0,
                 colors=gg.blade_colors(v0, rng, p))
        hosts.append((root[0], root[1], root[2] + 0.04))
    return hosts


# ================================================================ 材质

def _pick_broad_mat(rng, mats, p):
    """阔叶株用克隆材质（GC_Broad*），与蕨羽片批次分开以便区分描边宽度。"""
    roll = rng.random()
    if roll < p.get("accent_p", 0.0) and "broad_accent" in mats:
        return mats["broad_accent"]
    if roll < p.get("accent_p", 0.0) + p["blade2_p"]:
        return mats["broad_blade2"]
    return mats["broad_blade"]


def build_materials(src_key):
    src = gg.VARIANTS[src_key]
    mats = gg.build_materials(src)
    mats["bark"] = gg.make_mat("GC_Bark", (0.28, 0.20, 0.12), 0.92)
    # 克隆叶材质供阔叶株使用（同色，独立批次 → 独立描边宽度）
    for key in ("blade", "blade2", "accent"):
        if key in mats:
            cp = mats[key].copy()
            cp.name = "GC_Broad" + key.capitalize()
            mats["broad_" + key] = cp
    return mats


# ================================================================ 主流程

def build_fern(seed, variant_key, render_path=None, export_path=None):
    cfg = VARIANTS[variant_key]
    p = copy.deepcopy(BASE_PARAMS)
    src = gg.VARIANTS[cfg["src"]]
    p["accent_p"] = src.get("accent_p", 0.0)

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[game_fern] variant={variant_key}({cfg['label']}) seed={seed}")

    gg.clear_scene()
    mats = build_materials(cfg["src"])
    mesh = gg.MeshBatch()

    hosts_all = []
    n_plant = rng.randint(*p["plant_n"])
    for _ in range(n_plant):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(*p["spread"])
        center = (math.cos(a) * d, math.sin(a) * d, 0.0)
        if rng.random() < p["fern_ratio"]:
            hosts_all += add_fern_plant(rng, mats, mesh, center, p)
        else:
            hosts_all += add_broad_plant(rng, mats, mesh, center, p)

    # 变体点缀
    if "glow_n" in cfg and hosts_all:
        for _ in range(rng.randint(*cfg["glow_n"])):
            loc = rng.choice(hosts_all)
            gg.add_glow_bead(mesh, mats,
                             (loc[0], loc[1], loc[2] + 0.02), rng,
                             scale=rng.uniform(1.2, 1.7))
    if "flower_n" in cfg and hosts_all:
        nf = min(rng.randint(*cfg["flower_n"]), len(hosts_all))
        for loc in rng.sample(hosts_all, nf):
            gg.add_flower(mesh, mats, (loc[0], loc[1], loc[2] + 0.05), rng,
                          scale=rng.uniform(2.0, 2.6))
    if "crystal_n" in cfg:
        for _ in range(rng.randint(*cfg["crystal_n"])):
            a = rng.uniform(0.0, 6.283)
            d = rng.uniform(0.05, 0.25)
            gg.add_crystal_cluster(mesh, mats,
                                   (math.cos(a) * d, math.sin(a) * d, 0.01),
                                   rng)

    # 反壳描边：蕨羽片（GC_* 叶）细边 / 阔叶（GC_Broad*）粗边，按材质名分发
    for obj in mesh.flush():
        name = obj.data.materials[0].name if obj.data.materials else ""
        if name in ("GC_Blade", "GC_Blade2", "GC_Accent"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_fern"])
        elif name in ("GC_BroadBlade", "GC_BroadBlade2", "GC_BroadAccent"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_broad"])
        elif name in ("GC_Bark",):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_bark"])
        elif name in ("GC_FlowerP", "GC_FlowerC"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_deco"])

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
    print(f"[game_fern] verts={n_vert} size: h={maxz:.2f}m span={span:.2f}m")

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
        gg.render_preview(render_path, res=(640, 640))
        print(f"[game_fern] rendered {render_path}")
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
        print(f"[game_fern] exported {export_path}")

    print(f"[game_fern] done in {time.time() - t0:.1f}s")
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
                print(f"[game_fern] unknown --variant {variant!r}; "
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
            results.append(build_fern(
                seed + k * 101, key,
                render_path=os.path.join(outdir, f"fern_{key}.png")))
        print("\n[game_fern] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<6} "
                  f"seed={r['seed']:<5} h={r['h']}m span={r['span']}m "
                  f"verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "verdant"
        build_fern(seed, variant, render_path=render_path,
                   export_path=export_path)


if __name__ == "__main__":
    main()
