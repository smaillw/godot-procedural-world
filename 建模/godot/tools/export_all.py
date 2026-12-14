# -*- coding: utf-8 -*-
"""Godot 资产库批量导出 + 陈列场景生成。

用法：
    python export_all.py --export              # 批量调 Blender 导出缺失的 GLB
    python export_all.py --export --only rocks # 只导某一类（trees/rocks/grass）
    python export_all.py --gallery             # 生成 scenes/gallery.tscn 陈列场景
"""
import os
import subprocess
import sys
import time

BLENDER = r"C:\Program Files\Blender Foundation\Blender 4.5\blender.exe"
ROOT = r"d:\游戏\建模"
GODOT = os.path.join(ROOT, "godot")
VERIFY_GLB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "verify_glb.py")

# ---------------------------------------------------------------- 资产清单
# (category, out_name, script相对路径, seed, extra_args)
# script=None 表示不在自动导出范围（如已手动复制且无需重导的资产）
TREES = ["verdant", "ember", "glowmoon", "amethyst", "blossom"]
TREE_SPECIES = ["pine", "willow", "oak", "birch", "cherry", "palm"]
ROCKS = ["boulder", "cobble", "mossy", "shale", "crystal", "pebble",
         "pillar", "arch", "obelisk", "ore",
         "broken_pillar", "broken_arch", "broken_obelisk", "ruin_base", "rubble",
         "wall", "stairs", "stone_circle", "gravel", "cliff"]
RUIN_VARIANTS = {"pillar", "arch", "obelisk",
                 "broken_pillar", "broken_arch", "broken_obelisk",
                 "ruin_base", "stone_circle"}
ITEMS = ["fish", "meat", "drumstick", "berries", "ore", "bone",
         "mushroom", "egg", "feather", "wood", "flint", "gem",
         "carrot", "pumpkin", "axe", "torch", "bread", "rope"]
HARVEST = ["berry_full", "berry_depleted", "shroom_full", "shroom_depleted"]
HOUSES = ["dome", "tipi", "oval", "chief"]
PROPS = ["campfire", "fence", "rack", "totem", "dryrack", "grill",
         "door_panel", "fence_gate", "fence_corner", "ladder", "bridge"]
SHRUBS = ["verdant", "ember", "glowmoon", "amethyst", "blossom"]
FERNS = ["verdant", "ember", "glowmoon", "amethyst", "blossom"]
DEADWOOD = ["log", "broken_log", "stump", "log_mossy", "branch_pile"]
WATER = ["reeds_green", "reeds_dry", "lily_blossom", "lily_glow", "duckweed"]
CARPET = ["petals_blossom", "leaves_ember", "petals_glowmoon",
          "leaves_verdant", "moss_amethyst"]

MANIFEST = []
for i, v in enumerate(TREES):
    MANIFEST.append(("trees", v, r"tree-procedural\scripts\game_tree.py",
                     1 + i * 101, None))
for i, v in enumerate(TREE_SPECIES):     # 现实树种紧随 5 变体之后
    MANIFEST.append(("trees", v, r"tree-procedural\scripts\game_tree.py",
                     1 + (len(TREES) + i) * 101, ["--species", v]))
for i, v in enumerate(ROCKS):
    seed = 1 + i * 101
    if v in RUIN_VARIANTS:
        # 遗迹多变体：同一变体烘 3 个 seed（_a/_b/_c），世界生成时随机抽取
        for suffix, ds in (("a", 0), ("b", 1000), ("c", 2000)):
            MANIFEST.append(("rocks", f"{v}_{suffix}",
                             r"tree-procedural\scripts\rock.py",
                             seed + ds, ["--variant", v]))
    else:
        MANIFEST.append(("rocks", v, r"tree-procedural\scripts\rock.py",
                         seed, None))
for i, v in enumerate(TREES):  # 草变体与树同名同序
    MANIFEST.append(("grass", v, r"grass-procedural\scripts\game_grass.py",
                     1 + i * 101, None))
MEADOWS = ["verdant", "ember", "glowmoon", "amethyst", "blossom"]
for i, v in enumerate(MEADOWS):      # 大面积装饰草地（与草簇同名同序）
    MANIFEST.append(("grass", f"meadow_{v}",
                     r"grass-procedural\scripts\game_meadow.py",
                     1 + i * 101, ["--variant", v]))
for i, v in enumerate(["fairy_ring", "cluster"]):   # 林下蘑菇装饰
    MANIFEST.append(("grass", f"fungus_{v}",
                     r"grass-procedural\scripts\game_fungus.py",
                     1 + i * 101, ["--variant", v]))
for i, plant in enumerate(["berry", "shroom"]):
    for state in ("full", "depleted"):
        MANIFEST.append(("harvest", f"{plant}_{state}",
                         r"grass-procedural\scripts\game_harvest.py",
                         1 + i * 101,
                         ["--variant", plant, "--state", state]))
for i, v in enumerate(ITEMS):
    MANIFEST.append(("items", v, r"item-procedural\scripts\game_item.py",
                     1 + i * 101, None))
for i, v in enumerate(HOUSES):
    MANIFEST.append(("houses", v, r"house-procedural\scripts\game_house.py",
                     1 + i * 101, None))
for i, v in enumerate(PROPS):
    MANIFEST.append(("props", v, r"house-procedural\scripts\village_props.py",
                     1 + i * 101, None))
for i, v in enumerate(SHRUBS):
    MANIFEST.append(("shrubs", f"shrub_{v}",
                     r"grass-procedural\scripts\game_shrub.py",
                     1 + i * 101, ["--variant", v]))
for i, v in enumerate(FERNS):
    MANIFEST.append(("ferns", f"fern_{v}",
                     r"grass-procedural\scripts\game_fern.py",
                     1 + i * 101, ["--variant", v]))
for i, v in enumerate(DEADWOOD):
    MANIFEST.append(("deadwood", v,
                     r"grass-procedural\scripts\game_deadwood.py",
                     1 + i * 101, ["--variant", v]))
for i, v in enumerate(WATER):
    MANIFEST.append(("water", v,
                     r"grass-procedural\scripts\game_water.py",
                     1 + i * 101, ["--variant", v]))
for i, v in enumerate(CARPET):
    MANIFEST.append(("carpet", v,
                     r"grass-procedural\scripts\game_carpet.py",
                     1 + i * 101, ["--variant", v]))


def res_path(category, variant):
    return os.path.join(GODOT, "assets", "models", category, variant + ".glb")


# ---------------------------------------------------------------- 批量导出
def do_export(only=None):
    tasks = [m for m in MANIFEST if m[2] is not None]
    if only:
        tasks = [m for m in tasks if m[0] == only]
    print(f"[export] {len(tasks)} assets to export")
    failed = []
    t_all = time.time()
    for i, (category, variant, script, seed, extra) in enumerate(tasks, 1):
        out = res_path(category, variant)
        os.makedirs(os.path.dirname(out), exist_ok=True)
        cmd = [BLENDER, "--background", "--factory-startup",
               # Blender 不把脚本里的未捕获异常变成非零退出码（实测：只打 traceback，rc=0），
               # 对没有 --variant 守卫的脚本（game_terrain/world_tree）这会让"崩溃"看起来像"成功"，
               # 于是显式要求"任何 Python 异常 → 退出码 1"。
               "--python-exit-code", "1",
               "--python", os.path.join(ROOT, script), "--"]
        cmd += extra if extra else ["--variant", variant]
        cmd += [str(seed), "--export", out]
        t0 = time.time()
        p = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8",
                           errors="replace")
        dt = time.time() - t0
        ok = p.returncode == 0 and os.path.isfile(out)
        vmsg = ""
        if ok:  # 二次校验：GLB 容器/内容自检，杜绝“静默成功”
            v = subprocess.run([sys.executable, VERIFY_GLB, "--quiet", out],
                               capture_output=True, text=True, encoding="utf-8",
                               errors="replace",
                               env=dict(os.environ, PYTHONUTF8="1",
                                        PYTHONIOENCODING="utf-8"))
            if v.returncode != 0:
                ok = False
                vmsg = ("[verify_glb] %s rejected the exported file:"
                        % VERIFY_GLB) + "\n" + (v.stdout + v.stderr).strip()
        tag = "OK " if ok else "FAIL"
        print(f"[{i:2}/{len(tasks)}] {tag} {category}/{variant} seed={seed} ({dt:.0f}s)",
              flush=True)
        if not ok:
            tail = "\n".join((p.stdout + "\n" + p.stderr).splitlines()[-15:])
            if vmsg:
                print(vmsg)
            print(tail)
            failed.append((category, variant))
    print(f"[export] done in {time.time() - t_all:.0f}s, failed={len(failed)}")
    for c, v in failed:
        print(f"  FAILED: {c}/{v}")
    return 1 if failed else 0


# ---------------------------------------------------------------- 陈列场景
def layout():
    """返回 [(res, x, z), ...]：按类别分行网格排布。"""
    items = []
    for i, v in enumerate(TREES):                       # 树行 z=0，间距 5m
        items.append((f"trees/{v}", i * 5.0, 0.0))
    for i, v in enumerate(TREE_SPECIES):                # 树种行 z=3，间距 5m
        items.append((f"trees/{v}", i * 5.0, 3.0))
    rocks_show = [f"{v}_a" if v in RUIN_VARIANTS else v for v in ROCKS]
    for i, v in enumerate(rocks_show[:8]):              # 石材行1 z=6，间距 3m
        items.append((f"rocks/{v}", i * 3.0, 6.0))
    for i, v in enumerate(rocks_show[8:]):              # 石材行2 z=9.5
        items.append((f"rocks/{v}", i * 3.0, 9.5))
    small = [f"grass/{v}" for v in TREES] + [f"harvest/{v}" for v in HARVEST]
    for i, r in enumerate(small):                       # 草+采集物 z=13，间距 2m
        items.append((r, i * 2.0, 13.0))
    for i, v in enumerate(ITEMS):                       # 道具两排 z=16/18.5
        col = i % 9
        row = i // 9
        items.append((f"items/{v}", col * 2.0, 16.0 + row * 2.5))
    meadow = [f"grass/meadow_{v}" for v in TREES]
    for i, r in enumerate(meadow):                      # 草地单排版 z=22.5，间距 5.5m
        items.append((r, i * 5.5, 22.5))
    for i, v in enumerate(HOUSES):                      # 房屋行 z=27，间距 6m
        items.append((f"houses/{v}", i * 6.0, 27.0))
    for i, v in enumerate(PROPS):                       # 道具行 z=31，间距 3m
        items.append((f"props/{v}", i * 3.0, 31.0))
    for i, v in enumerate(SHRUBS):                      # 灌木行 z=35，间距 3m
        items.append((f"shrubs/shrub_{v}", i * 3.0, 35.0))
    for i, v in enumerate(FERNS):                       # 蕨类行 z=38，间距 2.5m
        items.append((f"ferns/fern_{v}", i * 2.5, 38.0))
    for i, v in enumerate(DEADWOOD):                    # 枯木行 z=41.5，间距 4m
        items.append((f"deadwood/{v}", i * 4.0, 41.5))
    for i, v in enumerate(WATER):                       # 水生行 z=45，间距 3m
        items.append((f"water/{v}", i * 3.0, 45.0))
    for i, v in enumerate(CARPET):                      # 地毯行 z=48.5，间距 4m
        items.append((f"carpet/{v}", i * 4.0, 48.5))
    return items


def look_at_basis(eye, target):
    """Godot 相机 -Z 朝前，返回 (x,y,z) 三个基向量。"""
    import math
    f = [target[i] - eye[i] for i in range(3)]
    n = math.sqrt(sum(c * c for c in f))
    f = [c / n for c in f]
    up = (0.0, 1.0, 0.0)
    r = [f[1] * up[2] - f[2] * up[1],
         f[2] * up[0] - f[0] * up[2],
         f[0] * up[1] - f[1] * up[0]]
    n = math.sqrt(sum(c * c for c in r))
    r = [c / n for c in r]
    u = [r[1] * f[2] - r[2] * f[1],
         r[2] * f[0] - r[0] * f[2],
         r[0] * f[1] - r[1] * f[0]]
    return r, u, [-c for c in f]


def do_gallery():
    items = layout()
    lines = [f"[gd_scene load_steps={len(items) + 6} format=3]", ""]
    for i, (res, _, _) in enumerate(items, 1):
        lines.append(f'[ext_resource type="PackedScene" '
                     f'path="res://assets/models/{res}.glb" id="{i}"]')
    lines += ["",
              '[sub_resource type="ProceduralSkyMaterial" id="101"]',
              "sky_top_color = Color(0.55, 0.7, 0.88, 1)",
              "sky_horizon_color = Color(0.85, 0.8, 0.7, 1)",
              "ground_bottom_color = Color(0.3, 0.27, 0.24, 1)",
              "ground_horizon_color = Color(0.7, 0.66, 0.56, 1)",
              "",
              '[sub_resource type="Sky" id="102"]',
              'sky_material = SubResource("101")',
              "",
              '[sub_resource type="Environment" id="103"]',
              "background_mode = 2",
              'sky = SubResource("102")',
              "ambient_light_source = 2",
              "ambient_light_energy = 0.55",
              "",
              '[sub_resource type="PlaneMesh" id="104"]',
              "size = Vector2(60, 40)",
              "",
              '[sub_resource type="StandardMaterial3D" id="105"]',
              "albedo_color = Color(0.25, 0.3, 0.2, 1)",
              "roughness = 1.0",
              "",
              '[node name="Gallery" type="Node3D"]',
              "",
              '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]',
              'environment = SubResource("103")',
              "",
              '[node name="Sun" type="DirectionalLight3D" parent="."]',
              "rotation = Vector3(-0.8727, -0.5236, 0)",
              "shadow_enabled = true",
              ""]
    eye = (14.0, 21.0, 40.0)
    target = (13.0, 0.0, 12.0)
    bx, by, bz = look_at_basis(eye, target)
    cam = ("transform = Transform3D("
           f"{bx[0]:.4f}, {bx[1]:.4f}, {bx[2]:.4f}, "
           f"{by[0]:.4f}, {by[1]:.4f}, {by[2]:.4f}, "
           f"{bz[0]:.4f}, {bz[1]:.4f}, {bz[2]:.4f}, "
           f"{eye[0]}, {eye[1]}, {eye[2]})")
    lines += ['[node name="Camera3D" type="Camera3D" parent="."]',
              cam, "current = true", "",
              '[node name="Ground" type="MeshInstance3D" parent="."]',
              'mesh = SubResource("104")',
              'surface_material_override/0 = SubResource("105")', ""]
    for i, (res, x, z) in enumerate(items, 1):
        name = res.replace("/", "_")
        lines += [f'[node name="{name}" parent="." instance=ExtResource("{i}")]',
                  f"transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, {x}, 0, {z})",
                  ""]
    out = os.path.join(GODOT, "scenes", "gallery.tscn")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines))
    print(f"[gallery] written {out} ({len(items)} instances)")
    return 0


if __name__ == "__main__":
    if "--export" in sys.argv:
        only = None
        if "--only" in sys.argv:
            i = sys.argv.index("--only")
            if i + 1 < len(sys.argv):
                only = sys.argv[i + 1]
        sys.exit(do_export(only))
    elif "--gallery" in sys.argv:
        sys.exit(do_gallery())
    else:
        print(__doc__)
        sys.exit(2)
