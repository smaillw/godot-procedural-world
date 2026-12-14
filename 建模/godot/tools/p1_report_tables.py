#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Render the P1 audit markdown tables from the static JSON artefacts. READ-ONLY."""
import json, os, collections

ART = r"D:\deepseek\_p1\art"
VB = json.load(open(os.path.join(ART, "vertex_budget.json"), encoding="utf-8"))
SA = json.load(open(os.path.join(ART, "static_audit.json"), encoding="utf-8"))
SW = json.load(open(r"D:\deepseek\_variantfix_check\sweep.json", encoding="utf-8"))

MiB = 1 << 20
ROOT = (SA.get("root") or r"D:\游戏\建模\godot").replace("/", "\\").rstrip("\\").lower()
# NOTE: keyed by FULL path, not basename -- 6 basenames collide across categories
# (grass<->trees: amethyst/blossom/ember/glowmoon/verdant; items<->rocks: ore.glb).
sw_by_path = {}
for f in SW["files"]:
    p = f["path"].replace("/", "\\").lower()
    if p.startswith(ROOT + "\\"):
        p = p[len(ROOT) + 1:]
    sw_by_path[p] = f

# per-asset rows
rows = []
for rel, d in VB["per_asset"].items():
    if "glb_bytes" not in d:
        continue
    cat = rel.split("/")[2]
    name = os.path.basename(rel)
    tri = (sw_by_path.get(rel.replace("/", "\\").lower()) or {}).get("triangles_total") or 0
    sb = d["sem_bytes"]
    rows.append({
        "cat": cat, "rel": rel, "name": name,
        "mb": d["glb_bytes"] / 1e6, "verts": d["verts"], "tris": tri,
        "pos": sb.get("POSITION", 0), "nrm": sb.get("NORMAL", 0),
        "col0": sb.get("COLOR_0", 0), "col1": sb.get("COLOR_1", 0),
        "idx": sb.get("INDICES", 0),
        "imgs": d["images"], "anims": d["animations"],
        "scn": (VB["glb_to_scn"].get(rel) or {}).get("scn"),
        "col1_flag": bool((sw_by_path.get(rel.replace(chr(47),chr(92)).lower()) or {}).get("has_color_1")),
    })

bycat = collections.defaultdict(list)
for r in rows:
    bycat[r["cat"]].append(r)

L = []
A = L.append
A("# P1 美术管线静态审计表（只读阶段产物）\n")
A("生成自 `static_audit.json` + `vertex_budget.json` + `verify_glb.py` 的 `sweep.json`。")
A("体积单位：MB = 10^6 字节；括号内 MiB = 2^20 字节。\n")

A("## 表 1  类别 × 文件数 × 体积 × 几何 × 贴图\n")
A("| 类别 | .glb 数 | 源 .glb (MB) | BIN 块 (MB) | 导入 .scn (MB) | 顶点数 | 三角面 | 内嵌贴图数 | 带 UV 数 | 带 COLOR_1 数 |")
A("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
tot = collections.Counter()
for c in sorted(bycat):
    rs = bycat[c]
    n = len(rs)
    mb = sum(r["mb"] for r in rs)
    scn = sum((r["scn"] or 0) for r in rs) / 1e6
    v = sum(r["verts"] for r in rs)
    t = sum(r["tris"] for r in rs)
    img = sum(r["imgs"] for r in rs)
    c1 = sum(1 for r in rs if r["col1_flag"])
    # BIN total for the category from category_agg
    binmb = (VB["cat_geometry"].get(c) or {})
    binall = sum(binmb.get(k, 0) for k in ("POSITION", "NORMAL", "COLOR_0",
                                          "COLOR_1", "TEXCOORD_0", "TEXCOORD_1",
                                          "TANGENT", "INDICES")) / 1e6
    A("| %s | %d | %.2f | %.2f | %.2f | %s | %s | %d | 0 | %d |" % (
        c, n, mb, binall, scn, f"{v:,}", f"{t:,}", img, c1))
    tot["n"] += n; tot["mb"] += mb; tot["scn"] += scn * 1e6
    tot["v"] += v; tot["t"] += t; tot["img"] += img; tot["c1"] += c1
    tot["bin"] += binall * 1e6
A("| **合计** | **%d** | **%.1f** | **%.1f** | **%.1f** | **%s** | **%s** | **%d** | **0** | **%d** |" % (
    tot["n"], tot["mb"], tot["bin"] / 1e6, tot["scn"] / 1e6,
    f'{tot["v"]:,}', f'{tot["t"]:,}', tot["img"], tot["c1"]))
A("")

A("## 表 2  体积大头：源 .glb 最大的 16 个资产\n")
A("| 资产 | 类别 | 源 .glb (MB) | 顶点数 | 三角面 | POSITION (MB) | NORMAL (MB) | COLOR_0 (MB) | 索引 (MB) | 导入 .scn (MB) |")
A("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|")
for r in sorted(rows, key=lambda x: -x["mb"])[:16]:
    A("| `%s` | %s | %.2f | %s | %s | %.2f | %.2f | %.2f | %.2f | %.2f |" % (
        r["rel"], r["cat"], r["mb"], f'{r["verts"]:,}', f'{r["tris"]:,}',
        r["pos"] / 1e6, r["nrm"] / 1e6, r["col0"] / 1e6, r["idx"] / 1e6, (r["scn"] or 0) / 1e6))
A("")

A("## 表 3  内嵌贴图审计 —— 结论：一个都没有\n")
A("| 项 | 值 |")
A("|---|---|")
A("| 121 个 .glb 中带 `images[]` 的 | **0** |")
A("| 内嵌贴图总数 | **0** |")
A("| 内嵌贴图字节总数 | **0.00 MB** |")
A("| 带 `TEXCOORD_0`（UV）的资产 | **0 / 121** |")
A("| 带 `TANGENT` 的资产 | **0 / 121** |")
A("| 带材质贴图引用（baseColor/normal/occlusion/emissive）的材质 | **0** |")
A("| 带 `COLOR_0` 顶点色的资产 | **121 / 121** |")
A("| 带 `COLOR_1` 顶点色的资产 | **84 / 121** |")
A("| 带动画的资产 | **0 / 121** |")
A("")
A("因此任务书里「按类别 × 分辨率 × 字节数」「size_limit / BC7 / BC5 / BC4 组合」"
  "这一整条子任务对本工程**不适用**：资产是纯顶点色几何体，没有任何贴图可限。\n")
A("`KHR_materials_emissive_strength` 39 个、`KHR_materials_specular` 15 个、"
  "`KHR_materials_transmission` 2 个、`KHR_materials_ior` 2 个 —— 都是无贴图的标量参数扩展。\n")

A("## 表 4  当前 .glb 导入设置（121 个文件完全一致，逐键统计）\n")
A("| import 键 | 取值 | 命中文件数 |")
A("|---|---|---:|")
for k, v in sorted(SA["key_universe"].items()):
    imp, key = k.split(" :: ", 1)
    if imp.strip('"') != "scene":
        continue
    for val, n in sorted(v.items()):
        A("| `%s` | `%s` | %d |" % (key, val, n))
A("")

A("## 表 5  tools/*.png 贴图导入设置（70 个文件完全一致）\n")
A("| import 键 | 取值 | 命中文件数 |")
A("|---|---|---:|")
for k, v in sorted(SA["key_universe"].items()):
    imp, key = k.split(" :: ", 1)
    if imp.strip('"') != "texture":
        continue
    for val, n in sorted(v.items()):
        A("| `%s` | `%s` | %d |" % (key, val, n))
A("")
A("这 70 个 PNG 是 `world_gen.gd:392` 写出的调试截图，**没有任何脚本或场景引用它们**"
  "（全项目只有 3 处 `.png` 字面量，其中 2 处在 `perf_probe.gd` 的注释/用法字符串里）。"
  "源 45.66 MiB + 导入 .ctex 37.61 MiB，合计约 83 MiB。\n")

A("## 表 6  导入产物与孤儿缓存\n")
A("| 项 | 文件数 | MiB | MB |")
A("|---|---:|---:|---:|")
for label, n, mib in [
    (".godot/imported 合计", 400, 144.31),
    (".scn（含 9 个孤儿）", 130, 106.68),
    (".ctex（70 个调试截图）", 70, 37.61),
    (".md5", 200, 0.02),
]:
    A("| %s | %d | %.2f | %.2f |" % (label, n, mib, mib * MiB / 1e6))
A("| 其中 9 个非 .md5 孤儿 .scn | 9 | 18.87 | 19.78 |")
A("")

open(os.path.join(ART, "audit_tables.md"), "w", encoding="utf-8").write("\n".join(L))
print("\n".join(L))
print("\nwrote", os.path.join(ART, "audit_tables.md"))
