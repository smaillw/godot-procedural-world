"""单株装饰灌木生成器 — 异世界风 · 饥荒描边风 · 纯 bpy 管线。

meadow 是连片低灌冠铺面，本脚本补「单株中层灌木」：1~1.5m 高，
3~5 根木质主枝散开 + 分层叶团交叠成冠，林地边缘 / 空地点缀用。
5 变体与草 / 树 / 草地配色配套：

    verdant 苍翠灌木   ember 焰秋灌木   glowmoon 蓝月灌木
    amethyst 紫晶灌木   blossom 绯花灌木

运行
====
    blender --background --factory-startup --python game_shrub.py -- --all [--seed 1]
    blender --background --factory-startup --python game_shrub.py -- --variant ember 7 --export out.glb
"""

import copy
import importlib.util
import math
import os
import random
import sys
import time

import bpy
from mathutils import Vector, noise

# ---- 导入草管线共享设施（MeshBatch/材质/描边/渲染）
_HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location(
    "game_grass", os.path.join(_HERE, "game_grass.py"))
gg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gg)

# ================================================================ 基础参数

BASE_PARAMS = dict(
    main_n=(3, 5),            # 主枝数（从基部散开）
    main_l=(0.52, 0.88),      # 主枝长（米）
    main_r=0.020,             # 主枝基部半径（米）→ 梢部 0.30×
    twig_n=(3, 6),            # 每主枝二级枝数
    twig_l=(0.16, 0.34),      # 二级枝长（米）
    node_leaf=(3, 5),         # 二级枝上互生小叶数
    stem_spread=(0.03, 0.09), # 基部散布半径（小 → 丛不中空）
    leaf_l=(0.34, 0.48),      # 枝顶超大叶长（饥荒式超大叶）
    side_leaf=(0.11, 0.20),   # 互生小叶长
    skirt_n=(14, 20),         # 底部裙叶数（贴地外扬，遮茎基）
    base_sink=0.04,           # 基部下沉埋地
    color_noise_amp=0.14,     # 顶点色亮度噪声
    color_noise_scale=8.0,
    color_jitter=0.08,        # 单叶色调抖动
    ao_base=0.66,             # 冠内假 AO：冠底压暗（顶点色）
    ao_h=0.45,
    blade2_p=0.18,            # 次色叶比例
    outline_leaf=0.0095,      # 叶描边（大叶需粗，占叶宽 ~5% 才显饥荒黑边）
    outline_bark=0.0035,      # 枝干描边（茎多没入叶丛，细描边防黑线穿帮）
    outline_deco=0.0050,      # 花 / 穗描边
)

# 变体：配色直接取同名草簇（src），点缀按变体差异
VARIANTS = dict(
    verdant=dict(label="苍翠灌木", src="verdant"),
    ember=dict(label="焰秋灌木", src="ember", twig_n=(1, 2)),
    glowmoon=dict(label="蓝月灌木", src="glowmoon", glow_n=(3, 5)),
    amethyst=dict(label="紫晶灌木", src="amethyst", crystal_n=(2, 4)),
    blossom=dict(label="绯花灌木", src="blossom", flower_n=(8, 12)),
)

# ================================================================ 基础几何

_L2_FACES = [(0, 1, 2), (0, 2, 3), (0, 3, 4), (0, 4, 5), (0, 5, 6), (0, 6, 7)]


def leaf_geo2(l, w, curl_l, curl_r):
    """灌木叶：8 顶点卵形大叶（宽点在 0.42l，边缘斜率连续无直角感）。"""
    return ([(0.0, 0.0, 0.0),
             (-w * 0.62, curl_l * 0.25, l * 0.16),
             (-w, curl_l * 0.60, l * 0.42),
             (-w * 0.55, curl_l * 0.90, l * 0.72),
             (0.0, (curl_l + curl_r) * 0.90, l),
             (w * 0.55, curl_r * 0.90, l * 0.72),
             (w, curl_r * 0.60, l * 0.42),
             (w * 0.62, curl_r * 0.25, l * 0.16)],
            _L2_FACES)


def taper_stem(pts, radii, sides=5):
    """多段细枝（含端盖），每环半径单独给定 → 枝干有粗细收分。

    radii 长度可与 pts 不同（自动线性重采样）。灌木主枝用它做
    "基部粗 20mm → 梢部 5mm"的木质收分，蕨叶柄也复用（4.2mm → 1.6mm）。
    """
    verts, faces = [], []
    n = len(pts)
    nr = len(radii)
    for i, pt in enumerate(pts):
        if nr == 1 or n == 1:
            r = radii[0]
        else:
            f = i * (nr - 1) / (n - 1)
            j = min(int(f), nr - 2)
            u = f - j
            r = radii[j] + (radii[j + 1] - radii[j]) * u
        for j2 in range(sides):
            a = 2.0 * math.pi * j2 / sides
            verts.append((pt[0] + math.cos(a) * r,
                          pt[1] + math.sin(a) * r, pt[2]))
    for i in range(n - 1):
        for j2 in range(sides):
            j3 = (j2 + 1) % sides
            faces.append((i * sides + j2, i * sides + j3,
                          (i + 1) * sides + j3, (i + 1) * sides + j2))
    c0 = len(verts)
    verts.append(pts[0])
    for j2 in range(sides):
        faces.append((c0, (j2 + 1) % sides, j2))
    c1 = len(verts)
    verts.append(pts[-1])
    rb = (n - 1) * sides
    for j2 in range(sides):
        faces.append((c1, rb + j2, rb + (j2 + 1) % sides))
    return verts, faces


def stem_geo(pts, r0, r1, sides=5):
    """多段细枝（含端盖），法线朝外；首末半径线性过渡。"""
    return taper_stem(pts, [r0, r1], sides)


# ================================================================ 叶茎丛

def _pick_leaf_mat(rng, mats, p):
    roll = rng.random()
    if roll < p.get("accent_p", 0.0) and "accent" in mats:
        return mats["accent"]
    if roll < p.get("accent_p", 0.0) + p["blade2_p"]:
        return mats["blade2"]
    return mats["blade"]


def add_bush(rng, mats, mesh, p, cfg):
    """饥荒浆果丛式叶茎丛：一茎一顶超大叶 + 侧叶，挤叠交连成丛。

    茎从基部散开，外圈矮斜、中心高挑；相邻大叶互相交叠遮蔽，
    无球面缝隙问题。返回茎顶挂点列表（花/珠/果用）。
    """
    n_main = rng.randint(*p["main_n"])
    bare_prob = 0.15 if "twig_n" in cfg else 0.0    # ember：部分裸枯枝
    hosts = []
    for k in range(n_main):
        a0 = 6.283 * k / n_main + rng.uniform(-0.30, 0.30)
        d = rng.uniform(0.015, p["stem_spread"][1])
        base = (math.cos(a0) * d, math.sin(a0) * d, -p["base_sink"])
        L = rng.uniform(*p["main_l"]) * (0.88 + 0.24 * rng.random())
        lean = rng.uniform(0.42, 0.78)          # 基部外倾角（0.42~0.78 弧度）
        drift = rng.uniform(-0.55, 0.55)        # 主枝侧向漂移 → 轮廓不规则
        seg = L / 4.0
        pts = [base]
        cur = base
        th = lean
        az = a0
        for i in range(4):
            t = (i + 1) / 4.0
            th = max(0.10, th - rng.uniform(0.05, 0.20))   # 逐段收直立（瓶形冠）
            az += drift * (1.0 - t) * 0.32
            cur = (cur[0] + math.sin(th) * math.cos(az) * seg,
                   cur[1] + math.sin(th) * math.sin(az) * seg,
                   cur[2] + math.cos(th) * seg)
            pts.append(cur)
        r0 = p["main_r"] * rng.uniform(0.85, 1.20)
        mesh.add(mats["bark"], *taper_stem(
            pts, [r0, r0 * 0.80, r0 * 0.62, r0 * 0.45, r0 * 0.30], sides=5))
        hosts.append(pts[-1])

        # ---- 主枝上的二级枝（互生小叶附着层）--------------------------
        for _j in range(rng.randint(*p["twig_n"])):
            tt = rng.uniform(0.28, 0.98)
            fseg = min(tt * 4.0, 3.0)
            ii = int(fseg)
            u = fseg - ii
            att = tuple(pts[ii][c] + (pts[ii + 1][c] - pts[ii][c]) * u
                        for c in range(3))
            taz = a0 + rng.choice((-1, 1)) * rng.uniform(0.55, 1.90)
            tl = rng.uniform(*p["twig_l"]) * (1.05 - 0.35 * tt)
            tth = rng.uniform(0.72, 1.12)       # 二级枝近水平外展
            tseg = tl / 2.0
            tp = [att]
            c2 = att
            for _i in range(2):
                c2 = (c2[0] + math.sin(tth) * math.cos(taz) * tseg,
                      c2[1] + math.sin(tth) * math.sin(taz) * tseg,
                      c2[2] + math.cos(tth) * tseg)
                tp.append(c2)
            if rng.random() < bare_prob:        # ember：裸枯枝
                mesh.add(mats["twig"], *taper_stem(
                    tp, [0.0045, 0.0028, 0.0016], sides=4))
                continue
            mesh.add(mats["bark"], *taper_stem(
                tp, [0.0048, 0.0030, 0.0018], sides=4))
            hosts.append(tp[-1])

            # 互生小叶：沿二级枝左右交替、叶长向梢递减
            nl = rng.randint(*p["node_leaf"])
            for n_i in range(nl):
                u2 = (n_i + rng.uniform(0.25, 0.95)) / nl
                ii2 = min(int(u2 * 2.0), 1)
                uu = u2 * 2.0 - ii2
                nd = tuple(tp[ii2][c] + (tp[ii2 + 1][c] - tp[ii2][c]) * uu
                           for c in range(3))
                la = taz + (0.0 if n_i % 2 == 0 else math.pi) \
                    + rng.uniform(-0.35, 0.35)
                ll = rng.uniform(*p["side_leaf"]) * (1.10 - 0.45 * u2)
                st = rng.uniform(0.55, 1.05)
                v0, f0 = leaf_geo2(ll, ll * rng.uniform(0.30, 0.40),
                                   ll * rng.uniform(0.10, 0.22),
                                   ll * rng.uniform(0.10, 0.22))
                v0 = gg.transform_points(v0, st, la)
                v0 = [(v[0] + nd[0], v[1] + nd[1], v[2] + nd[2]) for v in v0]
                mesh.add(_pick_leaf_mat(rng, mats, p), v0, f0,
                         colors=gg.blade_colors(v0, rng, p))

            # 二级枝顶超大叶（饥荒式大叶）：叶根回缩 12% 包住枝梢
            tilt = rng.uniform(0.38, 0.88)
            l = rng.uniform(*p["leaf_l"])
            w = l * rng.uniform(0.28, 0.34)
            curl = l * rng.uniform(0.18, 0.34)
            v0, f0 = leaf_geo2(l, w,
                               curl * rng.uniform(0.4, 1.0),
                               curl * rng.uniform(0.4, 1.0))
            v0 = gg.transform_points(v0, tilt, taz + rng.uniform(-0.4, 0.4))
            back = 0.12
            leaf_root = (tp[-1][0] - (tp[-1][0] - tp[-2][0]) * back,
                         tp[-1][1] - (tp[-1][1] - tp[-2][1]) * back,
                         tp[-1][2] - (tp[-1][2] - tp[-2][2]) * back)
            v0 = [(v[0] + leaf_root[0], v[1] + leaf_root[1],
                   v[2] + leaf_root[2]) for v in v0]
            mesh.add(_pick_leaf_mat(rng, mats, p), v0, f0,
                     colors=gg.blade_colors(v0, rng, p))

    # 底部裙叶：贴地外扬的中叶，遮住茎基空档形成灌木「裙底」
    for _ in range(rng.randint(*p["skirt_n"])):
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.05, 0.34)
        tilt = rng.uniform(1.05, 1.42)
        l = rng.uniform(*p["leaf_l"]) * rng.uniform(0.65, 0.95)
        v0, f0 = leaf_geo2(l, l * rng.uniform(0.30, 0.38),
                           l * rng.uniform(0.12, 0.22),
                           l * rng.uniform(0.12, 0.22))
        v0 = gg.transform_points(v0, tilt, a)
        base = (math.cos(a) * d, math.sin(a) * d,
                rng.uniform(0.02, 0.10))
        v0 = [(v[0] + base[0], v[1] + base[1], v[2] + base[2]) for v in v0]
        mesh.add(_pick_leaf_mat(rng, mats, p), v0, f0,
                 colors=gg.blade_colors(v0, rng, p))
    return hosts


# ================================================================ 变体点缀

def add_decor_shrub(rng, mats, mesh, hosts, p, cfg):
    """按变体挂点缀：枯枝 / 发光珠 / 晶簇 / 花团。"""
    if "twig_n" in cfg and rng.random() < 0.8:          # ember：顶部裸枯枝
        for _ in range(rng.randint(*cfg["twig_n"])):
            hx, hy, hz = rng.choice(hosts) if hosts else (0, 0, 1.0)
            a = rng.uniform(0.0, 6.283)
            l = rng.uniform(0.20, 0.34)
            p0 = (hx, hy, hz)
            p1 = (p0[0] + math.cos(a) * l * 0.4, p0[1] + math.sin(a) * l * 0.4,
                  p0[2] + l * rng.uniform(0.6, 1.0))
            p2 = (p1[0] + math.cos(a) * l * 0.35, p1[1] + math.sin(a) * l * 0.35,
                  p1[2] + l * rng.uniform(-0.05, 0.15))
            mesh.add(mats["twig"], *stem_geo([p0, p1, p2], 0.006, 0.0015,
                                             sides=4))
    if "glow_n" in cfg and hosts:                        # glowmoon：叶间光珠
        for _ in range(rng.randint(*cfg["glow_n"])):
            loc = rng.choice(hosts)
            gg.add_glow_bead(mesh, mats,
                             (loc[0] + rng.uniform(-0.04, 0.04),
                              loc[1] + rng.uniform(-0.04, 0.04),
                              loc[2] + rng.uniform(0.10, 0.16)), rng,
                             scale=rng.uniform(1.8, 2.4))
    if "flower_n" in cfg and hosts:                      # blossom：花团
        # 优先挂最高茎顶，花大显眼浮于叶丛之上
        top_hosts = sorted(hosts, key=lambda h: -h[2])
        nf = min(rng.randint(*cfg["flower_n"]), len(top_hosts))
        for loc in top_hosts[:nf]:
            gg.add_flower(mesh, mats, (loc[0], loc[1], loc[2] + 0.04), rng,
                          scale=rng.uniform(3.5, 4.5))
            if rng.random() < 0.30:                      # 部分花成对
                off = rng.uniform(0.06, 0.10)
                gg.add_flower(mesh, mats,
                              (loc[0] + rng.uniform(-off, off),
                               loc[1] + rng.uniform(-off, off),
                               loc[2] + rng.uniform(0.02, 0.07)), rng,
                              scale=rng.uniform(2.6, 3.4))
    if "crystal_n" in cfg:                               # amethyst：基部晶簇
        for _ in range(rng.randint(*cfg["crystal_n"])):
            a = rng.uniform(0.0, 6.283)
            d = rng.uniform(0.04, 0.14)
            gg.add_crystal_cluster(mesh, mats,
                                   (math.cos(a) * d, math.sin(a) * d, 0.02),
                                   rng)


# ================================================================ 材质

def build_materials(src_key):
    src = gg.VARIANTS[src_key]
    mats = gg.build_materials(src)
    mats["bark"] = gg.make_mat("GC_Bark", (0.30, 0.22, 0.13), 0.92)
    mats["twig"] = gg.make_mat("GC_Twig", (0.40, 0.27, 0.13), 0.95)
    # 冠体坨：叶海底色体（比叶色深 28%），完全遮挡防缝隙
    deep = tuple(c * 0.72 for c in src["blade"])
    body = gg.make_mat("GC_CanopyBody", deep, 0.92)
    gg._add_vcol_mul(body)
    mats["body"] = body
    return mats


# ================================================================ 主流程

def build_shrub(seed, variant_key, render_path=None, export_path=None):
    """生成一株灌木。返回统计 dict。"""
    cfg = VARIANTS[variant_key]
    p = copy.deepcopy(BASE_PARAMS)
    src = gg.VARIANTS[cfg["src"]]
    p["accent_p"] = src.get("accent_p", 0.0)
    p["blade2_p"] = 0.30

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[game_shrub] variant={variant_key}({cfg['label']}) seed={seed}")

    gg.clear_scene()
    mats = build_materials(cfg["src"])
    mesh = gg.MeshBatch()

    hosts_all = add_bush(rng, mats, mesh, p, cfg)
    add_decor_shrub(rng, mats, mesh, hosts_all, p, cfg)

    # 反壳描边
    for obj in mesh.flush():
        name = obj.data.materials[0].name if obj.data.materials else ""
        if name in ("GC_Blade", "GC_Blade2", "GC_Accent"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_leaf"])
        elif name in ("GC_Bark", "GC_Twig", "GC_CanopyBody"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_bark"])
        elif name in ("GC_FlowerP", "GC_FlowerC"):
            gg.add_inverted_hull(obj, mats["outline"], p["outline_deco"])

    # 量尺寸
    maxz = 0.0
    span = 0.0
    n_vert = 0
    minx = miny = 1e9
    maxx = maxy = -1e9
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or "GC_Ground" in obj.name:
            continue
        obj.data.update()
        n_vert += len(obj.data.vertices)
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x); maxx = max(maxx, co.x)
            miny = min(miny, co.y); maxy = max(maxy, co.y)
            maxz = max(maxz, co.z)
    span = max(maxx - minx, maxy - miny)
    print(f"[game_shrub] verts={n_vert} size: h={maxz:.2f}m span={span:.2f}m")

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
        gg.render_preview(render_path, res=(640, 720))
        print(f"[game_shrub] rendered {render_path}")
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
        print(f"[game_shrub] exported {export_path}")

    print(f"[game_shrub] done in {time.time() - t0:.1f}s")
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
                print(f"[game_shrub] unknown --variant {variant!r}; "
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
            results.append(build_shrub(
                seed + k * 101, key,
                render_path=os.path.join(outdir, f"shrub_{key}.png")))
        print("\n[game_shrub] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<6} "
                  f"seed={r['seed']:<5} h={r['h']}m span={r['span']}m "
                  f"verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "verdant"
        build_shrub(seed, variant, render_path=render_path,
                    export_path=export_path)


if __name__ == "__main__":
    main()
