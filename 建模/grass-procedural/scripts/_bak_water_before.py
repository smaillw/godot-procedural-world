"""水面植物生成器 — 异世界风 · 饥荒描边风 · 纯 bpy 管线。

湖岸 / 湖面装饰：芦苇丛（岸边）+ 睡莲（浮叶开花）+ 浮萍（纯贴水面）。
水面即 z=0 平面，茎叶基部下沉到水下被遮挡。5 个资产：

    reeds_green  苍翠芦苇丛     reeds_dry  枯黄芦苇丛
    lily_blossom 绯花睡莲       lily_glow  蓝月光莲
    duckweed     浮萍叶群

运行
====
    blender --background --factory-startup --python game_water.py -- --all [--seed 1]
    blender --background --factory-startup --python game_water.py -- --variant lily_glow 7 --export out.glb
"""

import copy
import importlib.util
import math
import os
import random
import sys
import time

import bpy

# ---- 共享设施：草管线 + 灌木几何（leaf_geo2 / stem_geo / 花珠点缀）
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
    reed_n=(14, 20),          # 芦苇根数
    reed_h=(0.85, 1.55),      # 芦苇秆高（乘 0.70~1.15 制造高差）
    reed_leaf=(0.25, 0.48),   # 苇叶长
    lily_n=(6, 9),            # 睡莲浮叶数
    lily_r=(0.11, 0.20),      # 浮叶半径
    lily_flower=1.4,          # 开花概率（每叶）
    duck_n=(36, 54),          # 浮萍叶数
    duck_r=(0.018, 0.040),    # 浮萍叶半径
    spread=0.36,              # 簇散布半径
    sink=0.14,                # 水下下沉深度
    color_noise_amp=0.13,
    color_noise_scale=9.0,
    color_jitter=0.08,
    blade2_p=0.22,
    outline_blade=0.0032,     # 苇叶 / 浮萍描边（细叶）
    outline_stem=0.0026,      # 秆 / 柄描边
    outline_head=0.0045,      # 穗 / 花描边
)

VARIANTS = dict(
    reeds_green=dict(label="苍翠芦苇", src="verdant", kind="reeds",
                     stem=(0.30, 0.32, 0.16), head=(0.38, 0.35, 0.18)),
    reeds_dry=dict(label="枯黄芦苇", src="ember", kind="reeds",
                   stem=(0.45, 0.37, 0.16), head=(0.68, 0.58, 0.34),
                   fluff=0.72),                 # 絮色提亮（干枯絮穗）
    lily_blossom=dict(label="绯花睡莲", src="blossom", kind="lily",
                      flower=True),
    lily_glow=dict(label="蓝月光莲", src="glowmoon", kind="lily",
                   flower=True, glow=True),
    duckweed=dict(label="浮萍", src="verdant", kind="duckweed"),
)

# ================================================================ 芦苇

def add_reed(rng, mats, mesh, p, base, colors):
    """一根芦苇：微弯细秆 + 顶部穗（长椭球，部分秆无穗）+ 中部 2~4 片垂叶。"""
    h = rng.uniform(*p["reed_h"]) * rng.uniform(0.70, 1.15)
    tilt = rng.uniform(0.08, 0.36)
    a = rng.uniform(0.0, 6.283)
    lean = rng.uniform(0.06, 0.22)          # 秆身弯曲侧偏
    p0 = (base[0], base[1], base[2])
    mid = (p0[0] + math.cos(a) * lean * 0.5 * h * 0.3,
           p0[1] + math.sin(a) * lean * 0.5 * h * 0.3, p0[2] + h * 0.55)
    top = (p0[0] + math.cos(a) * lean * h * 0.55,
           p0[1] + math.sin(a) * lean * h * 0.55, p0[2] + h)
    mesh.add(mats["stem"], *gs.stem_geo([p0, mid, top], 0.009, 0.005,
                                        sides=5))
    # 穗：仅 40~60% 的秆挂穗（自然丛不穗穗都有）
    if rng.random() < 0.50:
        s = rng.uniform(0.016, 0.026)
        hl = rng.uniform(0.09, 0.17)
        mesh.add(mats["head"], *gg.sphere_geo(lat=3, lon=5),
                 loc=(top[0] + math.cos(a) * hl * 0.35,
                      top[1] + math.sin(a) * hl * 0.35, top[2] + hl * 0.55),
                 scale=(s, s, hl))
    # 垂叶：2~4 片细长叶从中上部斜出下垂
    for _ in range(rng.randint(2, 4)):
        t = rng.uniform(0.25, 0.75)
        la = a + rng.uniform(-1.2, 1.2)
        px = p0[0] + (top[0] - p0[0]) * t
        py = p0[1] + (top[1] - p0[1]) * t
        pz = p0[2] + (top[2] - p0[2]) * t
        l = rng.uniform(*p["reed_leaf"])
        v0, f0 = gs.leaf_geo2(l, l * rng.uniform(0.10, 0.15),
                              l * 0.10, l * 0.10)
        v0 = gg.transform_points(v0, rng.uniform(0.7, 1.20), la)
        v0 = [(v[0] + px, v[1] + py, v[2] + pz) for v in v0]
        mat = colors(rng, mats)
        mesh.add(mat, v0, f0, colors=gg.blade_colors(v0, rng, p))


def build_reeds(rng, mats, mesh, p, cfg):
    """芦苇丛：基部聚拢上散开的簇。"""
    def pick(rng, mats):
        roll = rng.random()
        if roll < 0.18:
            return mats["accent"]
        if roll < 0.18 + p["blade2_p"]:
            return mats["blade2"]
        return mats["blade"]

    n = rng.randint(*p["reed_n"])
    for _ in range(n):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.0, 1.0) ** 0.7 * p["spread"]
        base = (math.cos(a) * d, math.sin(a) * d, -p["sink"] * 0.8)
        add_reed(rng, mats, mesh, p, base, pick)


# ================================================================ 睡莲

def lily_pad(r, seg=10, gap=0.85):
    """缺口圆浮叶（经典楔形裂口），法线朝上。"""
    verts, faces = [], []
    for i in range(seg):
        a = gap + (6.283 - gap) * i / (seg - 1)
        verts.append((math.cos(a) * r, math.sin(a) * r, 0.0))
    for i in range(0, seg - 2):
        faces.append((0, i + 1, i + 2))
    return verts, faces


def build_lily(rng, mats, mesh, p, cfg):
    """睡莲：缺口浮叶（边缘微翘 + 波浪 z）+ 水下短柄 + 花 / 光芯。"""
    def pick(rng, mats):
        roll = rng.random()
        if roll < 0.15 and "accent" in mats:   # glowmoon 源 accent_p=0 无此材质
            return mats["accent"]
        if roll < 0.15 + p["blade2_p"]:
            return mats["blade2"]
        return mats["blade"]

    n = rng.randint(*p["lily_n"])
    flowers = 0
    max_flowers = 2
    for _ in range(n):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.05, p["spread"])
        cx, cy = math.cos(a) * d, math.sin(a) * d
        r = rng.uniform(*p["lily_r"])
        az = rng.uniform(0.0, 6.283)
        lift = rng.uniform(0.012, 0.022)       # 边缘上翘
        wob = rng.uniform(0.006, 0.014)        # 波浪起伏
        v0, f0 = lily_pad(r)
        v0 = [(math.cos(az) * v[0] - math.sin(az) * v[1],
               math.sin(az) * v[0] + math.cos(az) * v[1],
               v[2] + lift * (v[0] ** 2 + v[1] ** 2) / (r * r)
               + wob * math.sin(3.0 * math.atan2(v[1], v[0]) + az))
              for v in v0]
        v0 = [(v[0] + cx, v[1] + cy, v[2] + 0.015) for v in v0]
        mesh.add(pick(rng, mats), v0, f0,
                 colors=gg.blade_colors(v0, rng, p))
        # 水下短柄
        mesh.add(mats["stem"], *gs.stem_geo(
            [(cx, cy, -p["sink"]), (cx, cy, 0.01)], 0.006, 0.004, sides=4))
        # 花 / 光芯：blossom 用五瓣花；glowmoon 用叶心光珠 + 环绕小珠
        if flowers < max_flowers and rng.random() < p["lily_flower"]:
            flowers += 1
            if "flower_p" in mats and cfg.get("flower") and \
                    not cfg.get("glow"):
                gg.add_flower(mesh, mats, (cx, cy, 0.035), rng,
                              scale=rng.uniform(2.0, 2.8))
            if cfg.get("glow"):
                gg.add_glow_bead(mesh, mats, (cx, cy, 0.022), rng,
                                 scale=rng.uniform(1.0, 1.25))
                for _ in range(2):
                    ba = rng.uniform(0.0, 6.283)
                    bd = r * rng.uniform(0.45, 0.75)
                    gg.add_glow_bead(
                        mesh, mats,
                        (cx + math.cos(ba) * bd, cy + math.sin(ba) * bd,
                         0.014), rng, scale=rng.uniform(0.40, 0.60))


# ================================================================ 浮萍

def build_duckweed(rng, mats, mesh, p, cfg):
    """浮萍：3~5 个团簇（叶间相互搭边成片）+ 少量散叶。"""

    def pick(rng, mats):
        roll = rng.random()
        if roll < 0.12:
            return mats["accent"]
        if roll < 0.12 + p["blade2_p"]:
            return mats["blade2"]
        return mats["blade"]

    def one_leaf(x, y):
        r = rng.uniform(0.026, 0.055)
        az = rng.uniform(0.0, 6.283)
        ca, sa = math.cos(az), math.sin(az)
        seg = 6
        v0 = [(ca * math.cos(6.283 * i / seg) * r
               - sa * math.sin(6.283 * i / seg) * r,
               sa * math.cos(6.283 * i / seg) * r
               + ca * math.sin(6.283 * i / seg) * r, 0.0)
              for i in range(seg)]
        v0 = [(v[0] + x, v[1] + y, 0.006 + rng.uniform(0.0, 0.008))
              for v in v0]
        f0 = [(0, i + 1, i + 2) for i in range(seg - 2)]
        mesh.add(pick(rng, mats), v0, f0,
                 colors=gg.blade_colors(v0, rng, p))

    # 团簇：每团 12~20 片搭边连片
    for _ in range(rng.randint(3, 5)):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.0, p["spread"] * 1.4)
        ccx, ccy = math.cos(a) * d, math.sin(a) * d
        for _ in range(rng.randint(12, 20)):
            la = rng.uniform(0.0, 6.283)
            ld = abs(rng.gauss(0.0, 0.16))
            one_leaf(ccx + math.cos(la) * ld, ccy + math.sin(la) * ld)
    # 散叶：漂浮零头
    for _ in range(rng.randint(8, 14)):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.0, p["spread"] * 2.0)
        one_leaf(math.cos(a) * d, math.sin(a) * d)


# ================================================================ 材质

def build_materials(cfg):
    mats = gg.build_materials(gg.VARIANTS[cfg["src"]])
    if cfg["kind"] == "reeds":
        mats["stem"] = gg.make_mat("GC_ReedStem", cfg["stem"], 0.90)
        mats["head"] = gg.make_mat("GC_ReedHead", cfg["head"], 0.88)
    else:                       # 睡莲水下柄 / 浮萍备用
        mats["stem"] = gg.make_mat("GC_ReedStem", (0.30, 0.30, 0.16), 0.90)
    if cfg.get("glow"):
        # 大面积高强发光在日光预览下必然洗白成纯白（项目教训）：
        # 压低发光强度保住青蓝光色，仅本变体场景内生效
        bsdf = mats["glow"].node_tree.nodes.get("Principled BSDF")
        bsdf.inputs["Emission Strength"].default_value = 3.0
    return mats


# ================================================================ 主流程

def build_water(seed, variant_key, render_path=None, export_path=None):
    cfg = VARIANTS[variant_key]
    p = copy.deepcopy(BASE_PARAMS)
    src = gg.VARIANTS[cfg["src"]]
    p["accent_p"] = src.get("accent_p", 0.0)

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[game_water] variant={variant_key}({cfg['label']}) seed={seed}")

    gg.clear_scene()
    mats = build_materials(cfg)
    mesh = gg.MeshBatch()

    if cfg["kind"] == "reeds":
        build_reeds(rng, mats, mesh, p, cfg)
    elif cfg["kind"] == "lily":
        build_lily(rng, mats, mesh, p, cfg)
    else:
        build_duckweed(rng, mats, mesh, p, cfg)

    # 反壳描边
    for obj in mesh.flush():
        name = obj.data.materials[0].name if obj.data.materials else ""
        if name in ("GC_Blade", "GC_Blade2", "GC_Accent"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_blade"])
        elif name in ("GC_ReedStem",):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_stem"])
        elif name in ("GC_ReedHead", "GC_FlowerP", "GC_FlowerC", "GC_Glow"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_head"])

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
    print(f"[game_water] verts={n_vert} size: h={maxz:.2f}m span={span:.2f}m")

    if render_path:
        gg.add_ground(mats, mesh, max(span * 0.9, 1.0) + 2.0)
        ground_objs = [o for o in mesh.flush() if "GC_Ground" in o.name]
        gg.setup_camera_lights(max(maxz, 0.30), span)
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
        gg.render_preview(render_path, res=(640, 560))
        print(f"[game_water] rendered {render_path}")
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
        print(f"[game_water] exported {export_path}")

    print(f"[game_water] done in {time.time() - t0:.1f}s")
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
                print(f"[game_water] unknown --variant {variant!r}; "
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
            results.append(build_water(
                seed + k * 101, key,
                render_path=os.path.join(outdir, f"water_{key}.png")))
        print("\n[game_water] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<6} "
                  f"seed={r['seed']:<5} h={r['h']}m span={r['span']}m "
                  f"verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "reeds_green"
        build_water(seed, variant, render_path=render_path,
                    export_path=export_path)


if __name__ == "__main__":
    main()
