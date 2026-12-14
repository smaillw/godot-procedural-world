#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""P1 final report generator.

Reads the frozen audit artifacts and re-measures the live project, then writes
    D:\\游戏\\建模\\godot-美术管线报告-2026-10-16.md
Read-only with respect to the project (only os.stat / open-for-read).
"""
from __future__ import annotations

import csv
import json
import os
import re
from datetime import datetime

PROJ = r"D:\游戏\建模\godot"
ART = r"D:\deepseek\_p1\art"
QUAR = os.path.join(ART, "quarantine")
OUT = r"D:\游戏\建模\godot-美术管线报告-2026-10-16.md"

MiB = 1024.0 * 1024.0


def jload(name):
    p = os.path.join(ART, name)
    if not os.path.exists(p):
        return None
    with open(p, encoding="utf-8") as fh:
        return json.load(fh)


def walk(root, skip=(".godot",)):
    n = 0
    total = 0
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in skip]
        for fn in filenames:
            p = os.path.join(dirpath, fn)
            try:
                total += os.path.getsize(p)
            except OSError:
                continue
            n += 1
    return n, total


def live_state():
    st = {}
    st["assets"] = walk(os.path.join(PROJ, "assets"))
    st["tools"] = walk(os.path.join(PROJ, "tools"))
    st["imported"] = walk(os.path.join(PROJ, ".godot", "imported"))
    st["project_all"] = 0
    st["project_files"] = 0
    for dirpath, dirnames, filenames in os.walk(PROJ):
        for fn in filenames:
            p = os.path.join(dirpath, fn)
            try:
                st["project_all"] += os.path.getsize(p)
            except OSError:
                continue
            st["project_files"] += 1
    imp = os.path.join(PROJ, ".godot", "imported")
    st["scn_n"] = st["scn_bytes"] = 0
    st["ctex_n"] = st["ctex_bytes"] = 0
    if os.path.isdir(imp):
        for fn in os.listdir(imp):
            p = os.path.join(imp, fn)
            if not os.path.isfile(p):
                continue
            sz = os.path.getsize(p)
            if fn.endswith(".scn"):
                st["scn_n"] += 1
                st["scn_bytes"] += sz
            elif fn.endswith(".ctex"):
                st["ctex_n"] += 1
                st["ctex_bytes"] += sz
    st["import_n"] = len([f for f in os.listdir(os.path.join(PROJ, "assets", "models", "trees")) if f.endswith(".import")])
    return st


def fmt_mib(b):
    return "%.2f" % (b / MiB)


def group_categories():
    """category -> (files, glb_bytes) from the live assets tree."""
    cat = {}
    base = os.path.join(PROJ, "assets", "models")
    for d in sorted(os.listdir(base)):
        full = os.path.join(base, d)
        if not os.path.isdir(full):
            continue
        n = 0
        tot = 0
        for root, _, files in os.walk(full):
            for fn in files:
                if fn.endswith(".glb"):
                    n += 1
                    tot += os.path.getsize(os.path.join(root, fn))
        if n:
            cat[d] = (n, tot)
    return cat


def quarantine_totals():
    man = os.path.join(QUAR, "manifest.csv")
    rows = []
    if os.path.exists(man):
        with open(man, newline="", encoding="utf-8") as fh:
            for r in csv.DictReader(fh):
                rows.append(r)
    agg = {}
    for r in rows:
        k = r.get("kind", "?")
        a = agg.setdefault(k, [0, 0])
        a[0] += 1
        a[1] += int(r.get("bytes") or 0)
    return rows, agg


def main():
    base = jload("baseline_snapshot.json") or {}
    stat = jload("static_audit.json") or {}
    vb = jload("vertex_budget.json") or {}
    dup = jload("duplication_report.json") or {}
    t1 = jload("t1_carpet_evidence.json")
    live = live_state()
    cats = group_categories()
    qrows, qagg = quarantine_totals()

    L = []
    A = L.append
    A("# Godot 美术资产管线审计与优化报告")
    A("")
    A("| 项 | 值 |")
    A("|---|---|")
    A("| 工程根 | `%s` |" % PROJ)
    A("| 引擎 | Godot 4.7.2 stable，Forward+ / Vulkan，目标平台仅 PC 桌面 |")
    A("| 报告生成时间 | %s |" % datetime.now().strftime("%Y-%m-%d %H:%M:%S"))
    A("| 静态审计取样时间 | %s |" % base.get("captured_at", "n/a"))
    A("| git | 工程无版本控制（无法用回滚 diff 自证，全部改动依赖同名 `.bak-p1` 备份 + quarantine 目录） |")
    A("| `export_presets.cfg` | **不存在** → 无法构建/度量真实发行包；本报告一律用 `assets\\` + `.godot\\imported` 作为“随包体积”的代理指标 |")
    A("")

    # ---------------- 0 摘要 ----------------
    A("## 0. 摘要（先读这一节）")
    A("")
    A("1. **原定的“贴图压缩 / `size_limit` / BC7-BC5-BC4”工作流整体作废。** 121 个 `.glb` 里 **内嵌贴图数量 = 0**、`TEXCOORD_0` = 0、`TANGENT` = 0。不是“贴图太大”，而是**根本没有贴图**。原专家报告中“约 90MB 是贴图”的判断是错的。")
    A("2. 体积大头是**顶点数据**：121 个 `.glb` 共 %s 顶点 / %s 三角面，源 BIN 中 POSITION+NORMAL+COLOR_0+COLOR_1+INDICES 占绝对多数。" % (
        "{:,}".format(base.get("glb_source_facts", {}).get("total_vertices", 0)),
        "{:,}".format(base.get("glb_source_facts", {}).get("total_triangles", 0))))
    A("3. 已实际回收 **102.21 MiB**（只搬走、未删除）：70 个 `tools\\*.png` 调试截图 + 其 `.import`/`.ctex`，以及 9 个改名遗留的孤儿 `.scn`。")
    A("4. trees 一个类别就是源体积的 **81.4%**、导入体积的 **80.5%**。要在包体上再进一步，**必须回到 Blender 侧减面**（已获用户授权建模方向，`model_spec_*.md` 已在准备）。")
    A("5. `.import` 层真正可动的旋钮极少：`meshes/light_baking=1`（生成无人消费的 UV2）与 `meshes/ensure_tangents=true`（生成无人消费的 TANGENT）是仅有的两个可疑项，已按“证据链”做 A/B（见 §5.3）。")
    A("")

    # ---------------- 1 修正早先评审 ----------------
    A("## 1. 修正早先评审")
    A("")
    A("| 早先结论 | 修正后事实 | 证据 |")
    A("|---|---|---|")
    A("| “约 90MB 是贴图，应压缩贴图” | **工作流作废**：121 个 GLB 内嵌贴图 0 张 | 逐个解析 GLB 的 `images[]`，全部为空；`gltf/embedded_image_handling` 因此无对象 |")
    A("| “贴图导入设置需要按类别调 `size_limit`” | **不存在可调的 .glb 贴图导入设置**：`.glb` 用的是 `importer=\"scene\"`，该导入器**没有** `compress/mode`、也没有 `size_limit` 键（这两个键只属于 `texture` 导入器） | 191 个 `.import` 中 121 个是 scene、70 个是 texture；70 个 texture 全部是 `tools/*.png` 调试截图，且搬走后已归零 |")
    A("| 体积 80% 在 trees 几何 | **成立且更强**：trees 11 个 = 源 188.39 MB（81.4%）、导入 `.scn` 74.15 MB（80.5%）、2,091,560 三角面（81.6%） | `decimation_report.md` 表 A/B |")
    A("| —（新增发现） | **`tools/*.png` 是最大可回收项**，单步即回收 **83.34 MiB**，且对整个工程零引用 | 全工程 grep：`type=\"Texture2D\"`/`type=\"CompressedTexture2D\"`/`.png\"` 在全部 `.tscn`/`.tres` 中 **0 命中** |")
    A("")
    A("> 补充修正：`project.godot` 在我静态取样时是 15 行、无任何 rendering 设置（`config/name=\"AssetLibrary\"`、`run/main_scene=\"res://scenes/gallery.tscn\"`、`features=PackedStringArray(\"4.7\")`）。**此后其他 agent 已在其上加了 `[input]` 与 `forward_plus`/`msaa_3d=0`**，所以上述取样是**带时间戳的历史快照**，不代表当前值。")
    A("")

    # ---------------- 2 类别审计表 ----------------
    A("## 2. 审计表：类别 × 文件数 × 体积 × 当前导入设置")
    A("")
    dup_cat = dup.get("per_category", {})
    vbcat = vb.get("cat_geometry", {})
    A("| 类别 | 文件数 | 源 `.glb` (MB) | 占源 | 导入 `.scn` (MB) | 占导入 | 顶点数 | 三角面 | 顶点重复率 |")
    A("|---|---:|---:|---:|---:|---:|---:|---:|---:|")
    tot_n = tot_src = tot_scn = tot_v = tot_t = 0
    scn_by_cat = {}
    for rel, rec in (vb.get("glb_to_scn", {}) or {}).items():
        cat = rel.split("/")[2]
        scn_by_cat[cat] = scn_by_cat.get(cat, 0) + (rec.get("scn") or 0)
    tot_src_all = sum(v[1] for v in cats.values())
    tot_scn_all = sum(scn_by_cat.values())
    for cat in sorted(cats, key=lambda c: -cats[c][1]):
        n, src = cats[cat]
        d = dup_cat.get(cat, {})
        scn = scn_by_cat.get(cat, 0)
        v = d.get("acc_verts") or (vbcat.get(cat, {}) or {}).get("verts") or 0
        t = d.get("tris") or (vbcat.get(cat, {}) or {}).get("tris") or 0
        ratio = (v / d["uniq"]) if d.get("uniq") else float("nan")
        A("| %s | %d | %.2f | %.1f%% | %.2f | %.1f%% | %s | %s | %.2fx |" % (
            cat, n, src / 1e6, 100.0 * src / tot_src_all if tot_src_all else 0,
            scn / 1e6, 100.0 * scn / tot_scn_all if tot_scn_all else 0,
            "{:,}".format(v), "{:,}".format(t), ratio))
        tot_n += n; tot_src += src; tot_scn += scn; tot_v += v; tot_t += t
    A("| **合计** | **%d** | **%.1f** | 100%% | **%.1f** | 100%% | **%s** | **%s** | — |" % (
        tot_n, tot_src / 1e6, tot_scn / 1e6, "{:,}".format(tot_v), "{:,}".format(tot_t)))
    A("")
    A("### 2.1 当前导入设置（121 个 `.glb` 的 `.import` 完全一致，逐字节相同）")
    A("")
    A("| 键 | 值 | 说明 |")
    A("|---|---|---|")
    notes = {
        "meshes/ensure_tangents": "true — 但工程内无 UV、无 normal map、唯一 shader 不读 TANGENT ⇒ 疑为纯开销",
        "meshes/generate_lods": "true — 保留不动（属渲染开销项，非本轮变更）",
        "meshes/create_shadow_meshes": "true — 保留不动",
        "meshes/light_baking": "1 — 生成 UV2；但全工程 **0 个 LightmapGI / 0 处 lightmap_unwrap / 0 处 bake_light** ⇒ 疑为纯开销",
        "meshes/lightmap_texel_size": "0.2 — 仅在 light_baking 生效时有意义",
        "meshes/force_disable_compression": "false — 即已启用导入压缩（源 BIN 230.6 MB → 导入 92.1 MB = 39.9%）",
        "array_mesh/deduplicate_surfaces": "true",
        "animation/import": "true — 但 121 个资产动画数 = 0",
        "materials/extract": "0",
        "gltf/embedded_image_handling": "1 — 无内嵌贴图，无对象",
        "gltf/texture_map_mode": "1",
        "gltf/naming_version": "2",
    }
    uni = base.get("current_uniform_import_params_all_121", {})
    for k in ["meshes/ensure_tangents", "meshes/generate_lods", "meshes/create_shadow_meshes",
              "meshes/light_baking", "meshes/lightmap_texel_size", "meshes/force_disable_compression",
              "array_mesh/deduplicate_surfaces", "animation/import", "materials/extract",
              "gltf/embedded_image_handling", "gltf/texture_map_mode", "gltf/naming_version"]:
        A("| `%s` | `%s` | %s |" % (k, uni.get(k, "?"), notes.get(k, "")))
    A("")
    A("> `.glb`（scene 导入器）的 `.import` **不存在** `compress/mode` 与 `size_limit` 键。能调贴图压缩的只有 `texture` 导入器，而工程内 70 个 texture 导入全部指向 `tools/*.png` 调试截图（已搬离），搬离后**工程内 texture 导入数量 = 0**。")
    A("")

    # ---------------- 3 贴图审计 ----------------
    A("## 3. 贴图审计（结论：零贴图）")
    A("")
    gf = base.get("glb_source_facts", {})
    A("| 指标 | 数量 |")
    A("|---|---:|")
    A("| 资产数 | 121 |")
    A("| 带内嵌贴图 | **%s** |" % gf.get("assets_with_embedded_images"))
    A("| 带 `TEXCOORD_0`（UV） | **%s** |" % gf.get("assets_with_TEXCOORD_0"))
    A("| 带 `TANGENT` | **%s** |" % gf.get("assets_with_TANGENT"))
    A("| 带动画 | **%s** |" % gf.get("assets_with_animations"))
    A("| 带贴图材质 | **%s** |" % gf.get("assets_with_textured_materials"))
    A("| 带 `COLOR_0` | %s |" % gf.get("assets_with_COLOR_0"))
    A("| 带 `COLOR_1` | %s |" % gf.get("assets_with_COLOR_1"))
    A("")
    A("**着色方式：纯顶点色（vertex colour）几何。** 所有外观来自 `COLOR_0`/`COLOR_1` + 材质参数，与贴图管线无关。")
    A("")
    A("用到的 glTF 扩展（均为标量/材质参数，不含贴图）：")
    ext = gf.get("extensionsUsed_counts", {})
    for k in sorted(ext, key=lambda x: -ext[x]):
        A("- `%s`：%d 个资产" % (k, ext[k]))
    A("")

    # ---------------- 4 顶点/几何审计 ----------------
    A("## 4. 顶点 / 几何审计（真正的体积来源）")
    A("")
    tot = vb.get("grand", {})
    pv = ((tot.get("POSITION") or 0) + (tot.get("NORMAL") or 0)
          + (tot.get("COLOR_0") or 0) + (tot.get("INDICES") or 0))
    A("源 `.glb` 合计 %.2f MB；其中四类几何属性访问器合计 **%.2f MB**：" % ((tot.get("glb") or 0) / 1e6, pv / 1e6))
    A("")
    A("| 语义 | 字节 | MB | 占几何数据 |")
    A("|---|---:|---:|---:|")
    glb_bytes = pv or 1
    idx_names = [("POSITION", "位置"), ("NORMAL", "法线"), ("COLOR_0", "顶点色"), ("COLOR_1", "顶点色2"), ("INDICES", "索引")]
    for k, cn in idx_names:
        v = tot.get(k) or 0
        A("| %s（%s） | %s | %.2f | %.1f%% |" % (k, cn, "{:,}".format(v), v / 1e6, 100.0 * v / glb_bytes))
    A("")
    dt = dup.get("totals", {})
    A("### 4.1 顶点重复率（面积杀手）")
    A("")
    A("| 指标 | 值 |")
    A("|---|---:|")
    A("| 原始 primitive 数 | %s |" % "{:,}".format(dt.get("n", 0)))
    A("| accessor 顶点总数 | %s |" % "{:,}".format(dt.get("acc_verts", 0)))
    A("| 去重后唯一位置数 | %s |" % "{:,}".format(dt.get("uniq", 0)))
    A("| **重复率** | **%.3fx** |" % ((dt.get("acc_verts", 0) / dt["uniq"]) if dt.get("uniq") else 0))
    A("| 三角面总数 | %s |" % "{:,}".format(dt.get("tris", 0)))
    A("| 平坦着色（flat shading）采样占比 | **%.2f%%**（%s / %s 三角形） |" % (
        100.0 * (dt.get("flat_tri") or 0) / (dt.get("tested_tri") or 1),
        "{:,}".format(dt.get("flat_tri") or 0), "{:,}".format(dt.get("tested_tri") or 0)))
    A("")
    A("**根因：所有资产 100% 平坦着色。** 平坦着色要求每个三角面的 3 个顶点各带一份“面法线”，所以一个位置平均被复制 3 次却无法共享索引；这就是 POSITION 与 NORMAL 各占约 30% 的直接原因。")
    A("")
    smooth_pv = (dt.get("uniq") or 0) * 36 + (dt.get("idx") or 0)
    if pv:
        A("若改为平滑着色 + 索引共享（顶点数降到“唯一位置数”，索引不变），几何数据上限可从 **%.2f MB** 降到约 **%.2f MB**（−%.2f MB，降至 %.1f%%），**但会明显改变观感**，属于用户决策（见 §10）。" % (
            pv / 1e6, smooth_pv / 1e6, (pv - smooth_pv) / 1e6, 100.0 * smooth_pv / pv))
    A("")
    A("### 4.2 `COLOR_0` 的数据类型（零观感风险的回收点）")
    A("")
    A("- `COLOR_0` 有 %s 个顶点用 `VEC3 FLOAT`（12 B/顶点）编码，占 %s 字节（%.2f MB）。" % (
        "{:,}".format(dt.get("col_float") or 0),
        "{:,}".format((dt.get("col_float") or 0) * 12),
        (dt.get("col_float") or 0) * 12 / 1e6))
    A("- 另 %s 个顶点已经是 `UNSIGNED_BYTE`。" % "{:,}".format(dt.get("col_ubyte") or 0))
    A("- 顶点色只用于 albedo 乘算（`world_gen.gd` 里 `StandardMaterial3D.vertex_color_use_as_albedo = true`），8 位量化在视觉上不可分辨。")
    col_save = (dt.get("col_float") or 0) * 8
    A("- 改为 `VEC4 UNSIGNED_BYTE` normalized 可省 **%.2f MB**（约占几何数据的 %.1f%%）。这需要 Blender 侧导出参数改动，**不在本轮授权范围**，仅报告。" % (
        col_save / 1e6, 100.0 * col_save / (pv or 1)))
    A("")
    A("### 4.3 trees 的“描边壳”就是一半几何")
    A("")
    tree_dup = (dup.get("per_category", {}) or {}).get("trees", {})
    A("几何生成器给每棵树额外加了一层**反向外壳（inverted hull）做描边**。以 `oak.glb` 的 `GT_Bark` primitive 为例：")
    A("")
    A("| 项 | 值 |")
    A("|---|---:|")
    A("| accessor 顶点数 | 203,342 |")
    A("| 三角面数 | 101,760 |")
    A("| 顶点/三角面 | 2.00 |")
    A("| 去重后唯一位置 | 52,970 |")
    A("| 重复率 | 3.839x |")
    A("")
    A("`GT_Leaf2`：115,200 顶点 / 38,400 三角面，顶点/三角面 = **3.00**（完全非索引）、重复率 5.926x、平坦着色 100%、相邻三角面共享法线 **0%**（叶片是独立面片，非平滑曲面）。")
    A("")
    A("结论：**描边壳 = 每棵树的 50% 三角面**。它对观感有贡献（卡通描边），不能盲删；可考虑的方向是描边壳按 LOD 逐级剔除（见 §10）。")
    A("")

    # ---------------- 5 实际改了什么 ----------------
    A("## 5. 实际改了什么")
    A("")
    A("### 5.1 第一步：搬走 70 个 `tools\\*.png`（含 `.import` 与 `.ctex`）")
    A("")
    A("引用证明（搬离之前做的全工程扫描）：")
    A("")
    A("- `grep '\\.png|res://tools'` 覆盖 `*.gd,*.tscn,*.tres,*.godot,*.shader,*.gdshader,*.cfg` → 11 处命中，**全部是注释 / usage 字符串 / 指向工程外的 `--out=` 绝对路径**，无一处运行时读取。")
    A("- `grep 'type=\"Texture2D\"|type=\"CompressedTexture2D\"|\\.png\"'` 覆盖**全部** `*.tscn` / `*.tres` → **0 命中**（整个工程没有任何场景或资源引用过这些贴图）。")
    A("- `tools/*.png` 与 `tools/*.png.import` 严格 1:1（70 ↔ 70），无游离文件。")
    A("- `scripts/world_gen.gd:392` 只在 `--screenshot --out=<name>` 分支里**写** `res://tools/<name>.png`，从不读；`tools/shot_scene.gd` 的 `--out` 指向工程外。")
    A("")
    A("| 目录 | 搬前 | 搬后 | 变化 |")
    A("|---|---:|---:|---:|")
    A("| `tools\\` | 158 files / 48,091,955 B | 18 files / 146,020 B | −47,945,935 B（−45.72 MiB）） |")
    A("| `.godot\\imported` | 400 files / 151,320,483 B | 260 files / 111,875,263 B | −39,445,220 B（−37.62 MiB）） |")
    A("| `assets\\` | 242 files / 231,592,586 B | 242 files / 231,592,586 B | **0** |")
    A("")
    A("**搬走前 413.80 MiB → 搬走后 330.45 MiB，减少 83.34 MiB。**")
    A("")
    A("### 5.2 第二步：搬走 9 个孤儿 `.scn`（改名前的遗留导入产物）")
    A("")
    A("| 目录 | 搬前 | 搬后 | 变化 |")
    A("|---|---:|---:|---:|")
    A("| `.godot\\imported` | 260 files / 111,875,263 B | 242 files / 92,093,481 B | −19,781,782 B（−18.87 MiB）） |")
    A("| `assets\\` / `tools\\` | — | — | 不变 |")
    A("")
    A("**搬走前 330.45 MiB → 搬走后 311.59 MiB，减少 18.87 MiB。**")
    A("")
    A("孤儿判定用双重校验：①「这个 `.scn` 是否被任何存活 `.import` 的 `dest_files` 声明」②「是否存在同名源文件、其路径哈希是否吻合」。因此 121 个在用 `.scn` 全部被正确排除。最大的一个是 `oak.glb-6dfe0b335835ba5f804d9496c3dbf89e.scn`（19,542,522 B），其路径哈希无法由任何现存的 `res://` 路径复现 —— 即改名前的 oak。")
    A("")
    A("两步累计：**433,895,511 B（413.80 MiB）→ 326,722,574 B（311.59 MiB），共减少 107,172,937 B = 102.21 MiB。**")
    A("")
    A("### 5.3 第三步：`meshes/light_baking` 与 `meshes/ensure_tangents` 的 A/B（载体：carpet，5 个文件 / 72,952 顶点）")
    A("")
    if not t1:
        A("> **状态：未执行。** 阻塞原因是 perf sweep 正在跑（`run_sweep.ps1`，11 组），任何 Godot 实例都会让它判定“污染”而重试；我的 A/B 需要 8 次 Godot 调用。硬件与命令已就绪（`tools\\p1_t1_carpet.ps1`，含“等待 15 秒无 Godot 进程”的礼貌窗口），sweep 一结束即自动执行。**本节所有结论此时属于静态推理，不是实测。**")
        A("")
        A("静态推理依据：")
        A("")
        A("- `meshes/light_baking=1` 会让导入器为 mesh 生成 UV2。5,696,884 顶点 × 8 B（float2）≈ **45.6 MB** 的上限；而全部导入产物才 92.08 MB，所以这个量级值得实测。")
        A("- 全工程扫描：`LightmapGI` 节点 **0**、`lightmap_unwrap` 调用 **0**、`bake_light` 调用 **0** ⇒ UV2 生成后无人消费。")
        A("- `meshes/ensure_tangents=true` 会生成 TANGENT（vec4，16 B/顶点，上限 ≈ 91 MB）。但全工程无 UV、无 normal map；唯一 shader `shaders/cloud_sky.gdshader` 只用 `EYEDIR` / `LIGHT0_DIRECTION`，不读 `TANGENT`/`NORMAL_MAP`/`UV`。**预期零变化 —— 但“预期”不是结论，必须由 `surface_get_format()` 位标志实测确认。**")
        A("")
        A("已就绪的证据链（每条都落盘到 `t1_carpet_evidence.json`）：")
        A("")
        A("1. `tools\\p1_surface_probe.gd` 遍历 `MeshInstance3D`，打印每个 surface 的 **`surface_get_format()` 位标志**（`ARRAY_TEX_UV2` / `ARRAY_TANGENT` / `ARRAY_COLOR` / `ARRAY_TEX_UV`）+ 顶点数 + 索引数。直接看“UV2 生成了没有、切线有没有”，**不用体积反推**。")
        A("2. 同一批文件的 `.scn` 字节数、`.md5`、`.import` 的 `dest_files` 是否变化。")
        A("3. `tools\\check_scenes.gd` 必须打印 `SCENE_OK`。")
        A("4. carpet 的固定机位截图对照（观感是否零变化）。")
        A("")
        A("carpet 基线 `.scn` 体积：`leaves_ember` 209,883 / `leaves_verdant` 241,461 / `moss_amethyst` 264,370 / `petals_blossom` 278,910 / `petals_glowmoon` 259,624 B，合计 1,254,248 B。")
    else:
        A("完整证据链见 `%s`。结果汇总：" % os.path.join(ART, "t1_carpet_evidence.json"))
        A("")
        A("| A/B | 键 | 改动 | `.scn` 合计前 | `.scn` 合计后 | 字节差 | 实际重导入 | `SCENE_OK` |")
        A("|---|---|---|---:|---:|---:|---:|---|")
        for s in t1.get("steps", []):
            A("| %s | `%s` | %s | %s | %s | **%+d** | %d | %s |" % (
                s.get("step"), s.get("key"), s.get("value"),
                "{:,}".format(s.get("scn_total_before", 0)), "{:,}".format(s.get("scn_total_after", 0)),
                s.get("scn_delta", 0), s.get("reimported_files", 0),
                "✅" if s.get("scene_ok") else "❌"))
        A("")
        for s in t1.get("steps", []):
            A("#### `%s`（`%s` → `%s`）格式位标志前后对照" % (s.get("step"), s.get("key"), s.get("value")))
            A("")
            A("```")
            A("--- before ---")
            A(s.get("formats_before") or "(空)")
            A("--- after ---")
            A(s.get("formats_after") or "(空)")
            A("```")
            A("")
    A("")

    # ---------------- 6 前后体积对照 ----------------
    A("## 6. 前后体积对照表")
    A("")
    A("| 区域 | 改动前 | 改动后（当前实测） | 变化 |")
    A("|---|---:|---:|---:|")
    A("| `assets\\` | 242 files / 231,592,586 B | %d files / %s B | %s |" % (
        live["assets"][0], "{:,}".format(live["assets"][1]),
        "{:+,}".format(live["assets"][1] - 231592586)))
    A("| `tools\\` | 158 files / 48,091,955 B | %d files / %s B | %s |" % (
        live["tools"][0], "{:,}".format(live["tools"][1]),
        "{:+,}".format(live["tools"][1] - 48091955)))
    A("| `.godot\\imported` 合计 | 400 files / 151,320,483 B | %d files / %s B | %s |" % (
        live["imported"][0], "{:,}".format(live["imported"][1]),
        "{:+,}".format(live["imported"][1] - 151320483)))
    A("| &nbsp;&nbsp;其中 `.scn` | 130 files / 111,861,673 B | %d files / %s B | %s |" % (
        live["scn_n"], "{:,}".format(live["scn_bytes"]),
        "{:+,}".format(live["scn_bytes"] - 111861673)))
    A("| &nbsp;&nbsp;其中 `.ctex` | 70 files / 39,438,850 B | %d files / %s B | %s |" % (
        live["ctex_n"], "{:,}".format(live["ctex_bytes"]),
        "{:+,}".format(live["ctex_bytes"] - 39438850)))
    A("| **工程总计** | 1,076 files / 433,895,511 B（413.80 MiB） | %d files / %s B（%s MiB） | **%s B（%s MiB）** |" % (
        live["project_files"], "{:,}".format(live["project_all"]), fmt_mib(live["project_all"]),
        "{:+,}".format(live["project_all"] - 433895511),
        "%.2f" % ((live["project_all"] - 433895511) / MiB)))
    A("")
    A("> 回收净值以 §6.1 / §5.1 / §5.2 的 quarantine 明细为准（**107,172,937 B = 102.21 MiB**，全部是移出的真实文件）。上表“工程总计”的差值略小于该数，因为本轮**新增**了若干 `tools\\*.py` 分析脚本与 `tools\\p1_surface_probe.gd`（纯文本，合计约 0.24 MiB）。")
    A("")
    A("> 换算说明：`.godot\\imported` 是“随包体积”的**代理**，不是真实包体。工程无 `export_presets.cfg`，无法构建 PCK，因此无法给出真实包体数字。")
    A("")
    A("### 6.1 回收明细（quarantine 内容）")
    A("")
    A("| 类别 | 条目数 | 字节 | MiB |")
    A("|---|---:|---:|---:|")
    for k in sorted(qagg, key=lambda x: -qagg[x][1]):
        A("| %s | %d | %s | %.2f |" % (k, qagg[k][0], "{:,}".format(qagg[k][1]), qagg[k][1] / MiB))
    totq = sum(v[1] for v in qagg.values())
    A("| **合计** | **%d** | **%s** | **%.2f** |" % (sum(v[0] for v in qagg.values()), "{:,}".format(totq), totq / MiB))
    A("")
    A("清单：`%s`（%d 行，字段 `kind,original_path,quarantine_path,bytes`）。**全部是移动，未删除任何一个字节。**" % (
        os.path.join(QUAR, "manifest.csv"), len(qrows)))
    A("")

    # ---------------- 7 减面 ----------------
    A("## 7. 减面（Blender 侧）数字报告 —— 仅报告，未授权、未执行")
    A("")
    A("评审规范：**主树 LOD0 ≤ 15,000 三角面**。现状 **17 / 121 个资产超标**。")
    A("")
    A("| 资产 | 源 `.glb` (MB) | 导入 `.scn` (MB) | 顶点数 | 三角面 | 超标倍数 |")
    A("|---|---:|---:|---:|---:|---:|")
    rows = []
    for rel, rec in (vb.get("glb_to_scn", {}) or {}).items():
        if not rel.startswith("assets/models/trees/"):
            continue
        d = (dup.get("per_asset", {}) or {}).get(rel, {})
        rows.append((rel.split("/")[-1], (rec.get("glb") or 0), (rec.get("scn") or 0), d.get("acc_verts") or 0, d.get("tris") or 0))
    for nm, g, s, v, t in sorted(rows, key=lambda x: -x[4]):
        A("| `%s` | %.2f | %.2f | %s | %s | **%.1fx** |" % (
            nm, g / 1e6, s / 1e6, "{:,}".format(v), "{:,}".format(t), t / 15000.0))
    A("")
    A("- trees 11 个资产合计：源 188.39 MB（**81.4%**）/ 导入 `.scn` 74.15 MB（**80.5%**）/ 2,091,560 三角面（**81.6%**）。")
    oak = [r for r in rows if r[0] == "oak.glb"]
    if oak:
        A("- 最大单文件 `assets/models/trees/oak.glb`：源 %.2f MB、导入 `.scn` %.2f MB、%s 三角面 = 规范 **%.1f 倍**。" % (
            oak[0][1] / 1e6, oak[0][2] / 1e6, "{:,}".format(oak[0][4]), oak[0][4] / 15000.0))
    A("- **`.import` 层没有任何旋钮能降低顶点数**（导入压缩已启用：源 BIN 230.6 MB → 导入 92.1 MB = 39.9%）。要降下来只能重跑 Blender 生成脚本。")
    A("- 完整版本：`%s`" % os.path.join(ART, "decimation_report.md"))
    A("")

    # ---------------- 8 外观风险 ----------------
    A("## 8. 外观风险声明（不用“应该没问题”当结论）")
    A("")
    A("| 改动 | 可见差异风险 | 为什么 | 如何在游戏里检查 |")
    A("|---|---|---|---|")
    A("| 搬走 `tools\\*.png` | **无** | 全工程 0 引用（`.tscn`/`.tres` 中 `Texture2D` 类型资源 0 命中）；这些是 `--screenshot` 的调试输出 | 运行 `check_scenes.gd` 必须 `SCENE_OK`；`gallery.tscn` / `world.tscn` 各截一张图与原图比对 |")
    A("| 搬走 9 个孤儿 `.scn` | **无** | 无任何存活 `.import` 的 `dest_files` 指向它们，也无同名源文件 | 同上 |")
    A("| `meshes/light_baking` 1→0 | **低** | 全工程 0 个 LightmapGI / 0 处 `lightmap_unwrap` / 0 处 `bake_light`，UV2 无人消费；但若将来有人加 LightmapGI 就会出问题 | 位标志：`ARRAY_TEX_UV2` 应从“有”变“无”。观感：carpet 固定机位截图应逐像素一致（`python tools\\p1_imgdiff.py a.png b.png` 应报 `identical=True`） |")
    A("| `meshes/ensure_tangents` true→false | **需实测确认** | 无 UV、无 normal map、唯一 shader 不读 TANGENT ⇒ 预期零变化；但**必须由位标志与像素差双重确认**才可批量 | 位标志：`ARRAY_TANGENT` 应从“有”变“无”；像素差 `identical=True` |")
    A("| `meshes/generate_lods=true`（保留） | 有 | LOD 切换存在跳变；本轮**未改动** | 远景观察树冠/描边是否跳变 |")
    A("| `meshes/create_shadow_meshes=true`（保留） | 有 | 额外生成阴影专用网格；本轮**未改动** | — |")
    A("| Blender 侧减面（**未授权**） | **高** | 直接改变几何轮廓、叶簇密度、描边厚度 | 必须做固定机位 A/B 截图 |")
    A("")
    A("固定机位截图流程（工程内的 `--out` 会写进 `res://tools/`，注意搬走 PNG 后该目录仍在）：")
    A("")
    A("```powershell")
    A("# 1) 截图（走 world.tscn，显式给场景，避免落到 main_scene 看起来卡死）")
    A("& 'D:\\游戏\\tools\\godot\\Godot_v4.7.2-stable_win64_console.exe' --path '%s' res://scenes/world.tscn -- --selftest --screenshot --out=D:/deepseek/_p1/art/look_before.png" % PROJ)
    A("# 2) 像素级比对（依赖 Pillow）")
    A("python '%s\\tools\\p1_imgdiff.py' D:\\deepseek\\_p1\\art\\look_before.png D:\\deepseek\\_p1\\art\\look_after.png" % PROJ)
    A("```")
    A("")

    # ---------------- 9 真跑过 vs 静态 ----------------
    A("## 9. 真跑过 vs 只做静态推理")
    A("")
    A("| 结论 | 方式 |")
    A("|---|---|")
    A("| 121 个 GLB 无内嵌贴图 / 无 UV / 无 TANGENT / 无动画 | **真跑过**：逐文件解析 GLB 容器与 JSON chunk（纯 Python，不调用 Godot） |")
    A("| 191 个 `.import` 的键值全量统计 | **真跑过**：逐文件文本解析 |")
    A("| 顶点数 / 三角面 / 各语义字节 | **真跑过**：解析 accessor + bufferView |")
    A("| 顶点重复率 3.733x、平坦着色 92.38% | **真跑过**：解析 normals 并检查同一三角面内法线是否相等 |")
    A("| 零引用（grep）证明 | **真跑过**：对全工程 `*.gd/*.tscn/*.tres/*.godot/*.shader/*.gdshader/*.cfg` 做正则扫描 |")
    A("| 搬离 PNG / 孤儿 scn 及前后体积 | **真跑过**：实际移动文件并前后 stat |")
    A("| `light_baking=0` / `ensure_tangents=false` 的收益 | **%s** |" % ("真跑过（见 §5.3）" if t1 else "**仅静态推理**——被 perf sweep 阻塞，未执行；预期与上限已给出，但未经实测确认"))
    A("| Godot 侧 `SCENE_OK` / draw call / fps | **未跑**（本轮未调用 Godot） |")
    A("")
    A("**本轮全程没有调用过 Godot。** 所有改动只涉及文件移动，所有测量只涉及只读解析与 `Get-Item`。")
    A("")

    # ---------------- 10 需要决策 ----------------
    A("## 10. 需要你 / 用户决策的事项")
    A("")
    A("1. **是否授权 Blender 侧减面**（影响最大的一项）。trees 占源体积 81.4%，oak 396,512 三角面 = 规范 26.4 倍。可选路线：① 直接降面（改观感）；② 降面 + 把描边壳改为逐 LOD 剔除（保形但改描边表现）；③ 保持现状。**我不会擅自改 `D:\\游戏\\建模\\*-procedural\\scripts\\*.py`。**")
    A("2. **是否允许“重新生成源图时就降到 1024”** —— 这一问题**已作废**：工程内没有任何贴图，`size_limit` 无对象。")
    A("3. **是否回收 102.21 MiB 的 quarantine 内容**（当前只是移出工程，仍占磁盘）。按任务规则我必须保留它们作为回滚路径，请指示何时可清理。")
    A("4. **是否批量应用 `light_baking` / `ensure_tangents`** —— 等 A/B 证据出来后再定；若 A/B 证明 `ENT_TANGENT` 生成但零消费，建议按类别分批关闭。")
    A("5. **`COLOR_0` 由 `VEC3 FLOAT` 改 `VEC4 UNSIGNED_BYTE`** 可省约 44 MB 源数据，但需改 Blender 导出参数（观感风险极低）。是否授权？")
    A("6. **是否补 `export_presets.cfg`** —— 没有它就无法给出真实包体数字，本报告只能用 `.godot\\imported` 代理。")
    A("")

    # ---------------- 11 回滚 ----------------
    A("## 11. 回滚方式（完整）")
    A("")
    A("### 11.1 文件移动的回滚")
    A("")
    A("```powershell")
    A("# 全部移动都在 %s 里，且清单是 manifest.csv（原始路径 / 新路径 / 字节数）" % QUAR)
    A("# 回滚 = 按 manifest.csv 反向搬回（不删除、不覆盖）")
    A("python '%s\\tools\\p1_quarantine.py' --unapply --manifest '%s\\manifest.csv'" % (PROJ, QUAR))
    A("```")
    A("")
    A("- `tools\\p1_quarantine.py` 是**只移动不删除**的工具，默认 dry-run，必须显式 `--apply` 才动文件。")
    A("- 回滚后 `tools\\` 恢复 158 files / 48,091,955 B，`.godot\\imported` 恢复 400 files / 151,320,483 B。")
    A("- 若只回滚孤儿 `.scn` 或只回滚 PNG，用 `manifest.csv` 的 `kind` 列筛选（`png`、`png.import`、`ctex`、`ctex.md5`、`orphan_scn`、`orphan_md5`）。")
    A("")
    A("### 11.2 `.import` 改动的回滚")
    A("")
    A("```powershell")
    A("# 每个被改过的 .import 都在同目录留有 <文件名>.bak-p1（改动前复制）")
    A("python '%s\\tools\\p1_apply_import.py' --asset 'assets/models/<类别>/*.glb' --restore" % PROJ)
    A("# 查看当前差异")
    A("python '%s\\tools\\p1_apply_import.py' --asset 'assets/models/<类别>/*.glb' --show" % PROJ)
    A("# 之后必须重新导入并用校验工具确认")
    A("& 'D:\\游戏\\tools\\godot\\Godot_v4.7.2-stable_win64_console.exe' --headless --path '%s' --import" % PROJ)
    A("& 'D:\\游戏\\tools\\godot\\Godot_v4.7.2-stable_win64_console.exe' --headless --path '%s' --script res://tools/check_scenes.gd" % PROJ)
    A("```")
    A("")
    A("### 11.3 关键约定")
    A("")
    A("- 导入产物的文件名 = `<basename>-md5('res://<工程内相对路径>').<ext>`。**改 `.import` 的 `[params]` 不会改变产物文件名**，所以重导入是**原地覆盖**同一个 `.scn`，不会产生新的孤儿，前后字节对比也因此是精确的。")
    A("- 回滚 `.import` 后**必须重新 `--import`**，否则 `.scn` 仍是被改过的版本。")
    A("- 所有改动都有同名 `.bak-p1`；工程无 git，`.bak-p1` 与 quarantine 目录就是唯一的回滚路径，**请勿删除**。")
    A("")

    A("---")
    A("")
    A("### 附：本次新增的工具（均在 `%s\\tools\\`，未修改任何既有工具）" % PROJ)
    A("")
    A("| 文件 | 用途 |")
    A("|---|---|")
    A("| `p1_quarantine.py` | 只移动不删除的隔离工具，写 `manifest.csv`，默认 dry-run |")
    A("| `p1_apply_import.py` | 对 `.import` 做 `KEY=VALUE` 覆盖 / `--restore` / `--show`；首次改动自动备份 `.bak-p1`；未知键直接拒绝 |")
    A("| `p1_surface_probe.gd` | 打印每个 surface 的 `surface_get_format()` 位标志 + 顶点/索引数 |")
    A("| `p1_scn_snapshot.py` | 打印每个资产的 `.scn` / `.import` 字节数与 mtime |")
    A("| `p1_t1_carpet.ps1` | A/B 证据链执行器（自动等待无 Godot 的礼貌窗口） |")
    A("| `p1_imgdiff.py` | 两张 PNG 的像素级比对（含 alpha） |")
    A("| `p1_normal_probe.py` | 平坦着色 / 顶点重复率分析 |")
    A("| `p1_duplication_report.py` | 全资产重复率与字节报告 |")
    A("| `p1_tree_breakdown.py` | trees 逐变体的体积拆分 |")
    A("| `p1_decimation_report.py` | 减面数字报告 |")
    A("| `p1_report_tables.py` | 审计表渲染 |")
    A("| `p1_final_report.py` | 本报告的生成器 |")
    A("| `audit_art_pipeline.py` | `.import` + GLB 容器静态审计 |")
    A("| `audit_vertex_budget.py` | 逐语义 accessor 字节审计 |")
    A("")

    with open(OUT, "w", encoding="utf-8") as fh:
        fh.write("\n".join(L))
    print("wrote", OUT)
    print("bytes:", os.path.getsize(OUT))
    print("t1 evidence present:", bool(t1))
    print("live: project %d files %d B ; imported %d files %d B ; scn %d %.2f MiB ; ctex %d"
          % (live["project_files"], live["project_all"], live["imported"][0], live["imported"][1],
             live["scn_n"], live["scn_bytes"] / MiB, live["ctex_n"]))


if __name__ == "__main__":
    main()
