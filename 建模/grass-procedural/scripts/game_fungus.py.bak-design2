"""林下蘑菇装饰生成器 — 蘑菇圈 / 小蘑菇群（异世界饥荒描边风 · 纯 bpy 管线）。

林下地面点缀，走"便宜但提气氛"路线：低顶点、批量铺设不心疼，
红帽毒蝇伞小比例点睛，棕/米白帽为主体。
复用 game_grass（gg）与 game_harvest（gh）的共享设施
（MeshBatch / 描边 / dome_geo / tube_geo / 相机灯光 / 渲染 / 地面）。

两个变体：
    fairy_ring  蘑菇圈：沿圆环 10~14 朵（留 1~2 个缺口），圈外散 2~3 朵
    cluster     小蘑菇群：中心 1 朵大的 + 周围 5~8 朵聚集，含纽扣幼菇

运行：
    blender --background --factory-startup --python game_fungus.py -- --all
    blender --background --factory-startup --python game_fungus.py -- \
        --variant fairy_ring 1 --render out.png
    blender --background --factory-startup --python game_fungus.py -- \
        --variant cluster 102 --export out.glb
"""

import importlib.util
import math
import os
import random
import sys
import time

import bpy
from mathutils import Vector

_HERE = os.path.dirname(os.path.abspath(__file__))


def _load(name, filename):
    spec = importlib.util.spec_from_file_location(
        name, os.path.join(_HERE, filename))
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


gg = _load("game_grass", "game_grass.py")
gh = _load("game_harvest", "game_harvest.py")

# ================================================================ 单朵蘑菇

# 帽色 → 材质键（红帽少量点睛，棕/米白为主体）
CAP_RED, CAP_BROWN, CAP_PALE = "cap_red", "cap_brown", "cap_pale"


def add_mushroom(mesh, M, rng, x, y, size, cap_key, spotted=False):
    """在 (x, y) 放一朵矮胖小蘑菇。size=1.0 约高 0.075m / 盖径 0.084m。

    柄用单段直管：多段弯折细管的反壳在折环处自交出黑色交叉纹
    （项目踩坑，见 game_item.build_mushroom）。
    """
    h = 0.075 * size
    r_cap = 0.042 * size
    r_stem = 0.014 * size
    a = rng.uniform(0.0, 6.283)
    lean = rng.uniform(0.04, 0.12) * h                  # 整朵微倾
    dx, dy = math.cos(a) * lean, math.sin(a) * lean
    top = (x + dx, y + dy, h)
    mesh.add(M["stem"], *gh.tube_geo(
        [(x, y, 0.0), top], [r_stem, r_stem * 0.72], sides=7))
    mesh.add(M[cap_key], *gh.dome_geo(3, 8), loc=top,
             scale=(r_cap, r_cap, r_cap * 0.62))
    if spotted:                                        # 毒蝇伞白点（半嵌贴深，避免盖缘探出）
        for _ in range(rng.randint(3, 5)):
            th = rng.uniform(0.25, 1.05)
            ph = rng.uniform(0.0, 6.283)
            sx = top[0] + r_cap * math.sin(th) * math.cos(ph) * 0.86
            sy = top[1] + r_cap * math.sin(th) * math.sin(ph) * 0.86
            sz = top[2] + r_cap * 0.62 * math.cos(th) * 0.88
            s = rng.uniform(0.006, 0.010) * size
            mesh.add(M["spot"], *gg.sphere_geo(3, 6),
                     loc=(sx, sy, sz), scale=(s, s, s * 0.6))


def _pick_cap(rng, reds_left):
    """红帽名额用完后只出棕/米白；否则按权重抽取（红 0.22 / 棕 0.45 / 白 0.33）。"""
    if reds_left > 0 and rng.random() < 0.22:
        return CAP_RED, reds_left - 1
    return (CAP_BROWN if rng.random() < 0.58 else CAP_PALE), reds_left


# ================================================================ 变体

def build_fairy_ring(rng, mesh, M):
    """蘑菇圈：圆环排布（留小缺口）+ 圈外散朵，中间留空。"""
    R = rng.uniform(0.32, 0.40)
    n = rng.randint(13, 16)
    # 一个小缺口：挖掉环上 1~2 个连续位
    gs = rng.randrange(n)
    gap = {(gs + k) % n for k in range(1, rng.randint(2, 3) + 1)}
    # 先定位置，再等角距挑 2~3 个红帽位（红帽沿圈分散，不挤在一处）
    pos = []
    for i in range(n):
        a = 2.0 * math.pi * i / n + rng.uniform(-0.13, 0.13)
        d = R + rng.uniform(-0.022, 0.022)
        pos.append((math.cos(a) * d, math.sin(a) * d, i not in gap))
    alive = [i for i, (_, _, ok) in enumerate(pos) if ok]
    n_red = min(rng.randint(2, 3), len(alive))
    red_idx = {alive[k * len(alive) // n_red] for k in range(n_red)}
    for i, (x, y, ok) in enumerate(pos):
        if not ok:
            continue
        cap = CAP_RED if i in red_idx else (
            CAP_BROWN if rng.random() < 0.58 else CAP_PALE)
        add_mushroom(mesh, M, rng, x, y,
                     rng.uniform(0.75, 1.10), cap, spotted=(cap == CAP_RED))
    reds = 0                                          # 圈外散朵不出红帽
    for _ in range(rng.randint(2, 3)):                 # 圈外散落的小朵
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.48, 0.58)
        cap = CAP_BROWN if rng.random() < 0.58 else CAP_PALE
        add_mushroom(mesh, M, rng,
                     math.cos(a) * d, math.sin(a) * d,
                     rng.uniform(0.55, 0.78), cap, spotted=False)


def build_cluster(rng, mesh, M):
    """小蘑菇群：中心略大一朵 + 周围铺开的中小朵，含 1~2 个纽扣幼菇。"""
    cap = CAP_RED if rng.random() < 0.5 else (
        CAP_BROWN if rng.random() < 0.58 else CAP_PALE)
    add_mushroom(mesh, M, rng, 0.0, 0.0,
                 rng.uniform(1.00, 1.12), cap, spotted=(cap == CAP_RED))
    reds = 0 if cap == CAP_RED else rng.randint(1, 2)
    for _ in range(rng.randint(6, 8)):
        a = rng.uniform(0.0, 6.283)
        d = 0.04 + rng.random() ** 1.3 * 0.24          # 内密外疏，铺得开
        cap, reds = _pick_cap(rng, reds)
        add_mushroom(mesh, M, rng,
                     math.cos(a) * d, math.sin(a) * d,
                     rng.uniform(0.60, 0.95), cap, spotted=(cap == CAP_RED))
    for _ in range(rng.randint(1, 2)):                 # 纽扣幼菇
        a = rng.uniform(0.0, 6.283)
        d = rng.uniform(0.03, 0.16)
        cap, reds = _pick_cap(rng, reds)
        add_mushroom(mesh, M, rng,
                     math.cos(a) * d, math.sin(a) * d,
                     rng.uniform(0.40, 0.55), cap, spotted=False)


# ================================================================ 材质 / 流程

_COLORS = dict(
    stem=(0.82, 0.78, 0.66),
    cap_red=(0.60, 0.15, 0.13),
    cap_brown=(0.42, 0.28, 0.15),
    cap_pale=(0.70, 0.62, 0.46),
    spot=(0.93, 0.90, 0.80),
)

VARIANTS = dict(
    fairy_ring=dict(
        label="蘑菇圈", build=build_fairy_ring,
        outline=dict(stem=0.004, cap_red=0.004,
                     cap_brown=0.004, cap_pale=0.004),
        smooth=("stem", "cap_red", "cap_brown", "cap_pale"),
    ),
    cluster=dict(
        label="小蘑菇群", build=build_cluster,
        outline=dict(stem=0.004, cap_red=0.004,
                     cap_brown=0.004, cap_pale=0.004),
        smooth=("stem", "cap_red", "cap_brown", "cap_pale"),
    ),
)


def build_materials():
    M = {part: gg.make_mat(f"FG_{part}", color, 0.85)
         for part, color in _COLORS.items()}
    outline = gg.make_mat("FG_Outline", (0.02, 0.02, 0.02, 1.0), rough=1.0,
                          emission=(0.02, 0.02, 0.02, 1.0),
                          emission_strength=1.0)
    outline.use_backface_culling = True
    M["outline"] = outline
    return M


def build_one(key, seed):
    rng = random.Random(seed)
    v = VARIANTS[key]
    M = build_materials()
    mesh = gg.MeshBatch()
    v["build"](rng, mesh, M)
    objs = mesh.flush()
    for obj in objs:
        part = obj.data.materials[0].name[3:] if obj.data.materials else ""
        if part in v["smooth"]:
            for poly in obj.data.polygons:
                poly.use_smooth = True
        w = v["outline"].get(part, 0.0)
        if w:
            gg.add_inverted_hull(obj, M["outline"], w)
    return objs


def measure_all(objs):
    minx = miny = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in objs:
        obj.data.update()
        n_vert += len(obj.data.vertices)
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x); maxx = max(maxx, co.x)
            miny = min(miny, co.y); maxy = max(maxy, co.y)
            maxz = max(maxz, co.z)
    return maxz, max(maxx - minx, maxy - miny), n_vert


def run_variant(key, seed, render_path=None, export_path=None):
    t0 = time.time()
    print(f"[game_fungus] variant={key}({VARIANTS[key]['label']}) seed={seed}")
    gg.clear_scene()
    objs = build_one(key, seed)
    maxz, span, n_vert = measure_all(objs)
    print(f"[game_fungus] verts={n_vert} h={maxz:.2f}m span={span:.2f}m")

    if render_path:
        gh.add_ground_disc(max(span * 0.9, 1.2) + 3.0)
        gh.setup_camera_lights(maxz, span)
        gg.render_preview(render_path)
        print(f"[game_fungus] rendered {render_path}")

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "ground" in obj.name.lower():
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)),
                    exist_ok=True)
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[game_fungus] exported {export_path}")

    print(f"[game_fungus] done in {time.time() - t0:.1f}s")
    return dict(variant=key, h=round(maxz, 2), span=round(span, 2),
                verts=n_vert)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed, variant, do_all = 1, None, False
    render_path = export_path = outdir = None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--all":
            do_all = True; i += 1
        elif arg == "--variant" and i + 1 < len(argv):
            variant = argv[i + 1]; i += 2
            if variant not in VARIANTS:
                print(f"[game_fungus] unknown --variant {variant!r}; "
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

    script_dir = os.path.dirname(os.path.abspath(__file__))
    if outdir is None:
        outdir = os.path.normpath(os.path.join(script_dir, "..", "previews"))

    if do_all:
        results = []
        for k, key in enumerate(VARIANTS):
            results.append(run_variant(
                key, 1 + k * 101,
                render_path=os.path.join(outdir, f"fungus_{key}.png")))
        print("\n[game_fungus] ===== 批量结果 =====")
        for r in results:
            print(f"  {r['variant']:<11} h={r['h']}m span={r['span']}m "
                  f"verts={r['verts']}")
    elif variant in VARIANTS:
        run_variant(variant, seed, render_path=render_path,
                    export_path=export_path)
    else:
        print(f"[game_fungus] unknown --variant {variant!r}; "
              f"legal variants = {sorted(VARIANTS)}", file=sys.stderr)
        raise SystemExit(64)


if __name__ == "__main__":
    main()
