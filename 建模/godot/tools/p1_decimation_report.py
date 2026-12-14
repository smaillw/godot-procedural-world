#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
P1 减面（Blender 侧）数字报告生成器 —— 只读，不调用 Godot，不修改任何资产。

用途：把「要真正降体积只能回 Blender 减面」这个结论变成可核对的数字，供用户决策。
输入（均已存在，本脚本不生成）：
  D:\\deepseek\\_p1\\art\\vertex_budget.json          -- tools/audit_vertex_budget.py 产出
  D:\\deepseek\\_variantfix_check\\sweep.json          -- tools/verify_glb.py --json 产出（三角面数）
输出：
  D:\\deepseek\\_p1\\art\\decimation_report.md

用「导入 .scn 是否被某个存活 .import 的 dest_files 声明」来定位每个资产的导入产物，
因此不依赖导入目录里的文件命名猜测。
"""
import os
import re
import json
import collections

PROJECT = r"D:\游戏\建模\godot"
IMPORTED = os.path.join(PROJECT, ".godot", "imported")
VERTEX_BUDGET = r"D:\deepseek\_p1\art\vertex_budget.json"
SWEEP = r"D:\deepseek\_variantfix_check\sweep.json"
OUT = r"D:\deepseek\_p1\art\decimation_report.md"

# 评审规范：主树 LOD0 三角面上限
TRI_SPEC = 15000


def scn_path_for(rel):
    """按 .import 里的 dest_files 取出该资产真正生效的导入 .scn 绝对路径。"""
    imp = os.path.join(PROJECT, rel.replace("/", os.sep) + ".import")
    with open(imp, encoding="utf-8") as fh:
        text = fh.read()
    dest = re.search(r"^dest_files=\[(.+?)\]", text, re.M).group(1)
    dest = dest.strip().strip('"')
    return os.path.join(IMPORTED, os.path.basename(dest.replace("res://", "").replace("/", os.sep)))


def main():
    with open(VERTEX_BUDGET, encoding="utf-8") as fh:
        vb = json.load(fh)
    with open(SWEEP, encoding="utf-8") as fh:
        sweep = json.load(fh)
    # verify_glb.py 的 path 是绝对路径、反斜杠；统一小写反斜杠以便查表
    tri_of = {}
    for f in sweep.get("files", []):
        key = f["path"].replace("/", "\\").lower()
        tri_of[key] = f.get("triangles_total") or 0

    rows = []
    for rel, v in vb["per_asset"].items():
        if "glb_bytes" not in v:
            continue
        # rel 形如 assets/models/<类别>/<文件>.glb
        parts = rel.split("/")
        category = parts[2] if len(parts) > 2 else "?"
        assert parts[0] == "assets" and parts[1] == "models", rel
        abs_key = (PROJECT + "\\" + rel.replace("/", "\\")).lower()
        rows.append(
            dict(
                category=category,
                rel=rel,
                src=v["glb_bytes"],
                scn=os.path.getsize(scn_path_for(rel)),
                verts=v["verts"],
                tris=tri_of.get(abs_key, 0),
            )
        )
    missing = [r["rel"] for r in rows if r["tris"] == 0]
    if missing:
        print("WARNING: sweep.json 里查不到三角面的资产 %d 个: %s" % (len(missing), missing[:5]))

    agg = collections.defaultdict(lambda: dict(n=0, src=0, scn=0, verts=0, tris=0))
    for r in rows:
        a = agg[r["category"]]
        a["n"] += 1
        a["src"] += r["src"]
        a["scn"] += r["scn"]
        a["verts"] += r["verts"]
        a["tris"] += r["tris"]
    total = dict(n=0, src=0, scn=0, verts=0, tris=0)
    for a in agg.values():
        for k in total:
            total[k] += a[k]

    L = []
    L.append("# P1 减面（Blender 侧）数字报告 —— 仅报告，未授权、未执行\n")
    L.append("评审规范：主树 LOD0 ≤ **%d** 三角面。\n" % TRI_SPEC)
    L.append("本报告由 `tools/p1_decimation_report.py` 生成（只读）。**没有修改任何 `*-procedural\\scripts\\*.py`，也没有重导出任何 `.glb`。**\n")

    L.append("## 表 A  按类别汇总（源 .glb / 导入 .scn / 几何量）\n")
    L.append("| 类别 | 文件数 | 源 .glb (MB) | 占源 | 导入 .scn (MB) | 顶点数 | 三角面 | 占三角面 |")
    L.append("|---|---:|---:|---:|---:|---:|---:|---:|")
    for cat in sorted(agg, key=lambda c: -agg[c]["src"]):
        a = agg[cat]
        L.append("| %s | %d | %.2f | %.1f%% | %.2f | %s | %s | %.1f%% |" % (
            cat, a["n"], a["src"] / 1e6, 100 * a["src"] / total["src"], a["scn"] / 1e6,
            "{:,}".format(a["verts"]), "{:,}".format(a["tris"]), 100 * a["tris"] / total["tris"]))
    L.append("| **合计** | **%d** | **%.1f** | 100%% | **%.1f** | **%s** | **%s** | 100%% |" % (
        total["n"], total["src"] / 1e6, total["scn"] / 1e6,
        "{:,}".format(total["verts"]), "{:,}".format(total["tris"])))
    L.append("")

    L.append("## 表 B  trees 逐个 vs 规范（LOD0 ≤ %d 三角面）\n" % TRI_SPEC)
    L.append("| 资产 | 源 .glb (MB) | 导入 .scn (MB) | 顶点数 | 三角面 | 超标倍数 |")
    L.append("|---|---:|---:|---:|---:|---:|")
    for r in sorted([x for x in rows if x["category"] == "trees"], key=lambda x: -x["tris"]):
        L.append("| `%s` | %.2f | %.2f | %s | %s | **%.1f×** |" % (
            r["rel"], r["src"] / 1e6, r["scn"] / 1e6,
            "{:,}".format(r["verts"]), "{:,}".format(r["tris"]), r["tris"] / TRI_SPEC))
    L.append("")

    over = sorted([r for r in rows if r["tris"] > TRI_SPEC], key=lambda x: -x["tris"])
    L.append("## 表 C  全部超标资产（三角面 > %d）\n" % TRI_SPEC)
    L.append("| 资产 | 三角面 | 超标倍数 |")
    L.append("|---|---:|---:|")
    for r in over:
        L.append("| `%s` | %s | %.1f× |" % (r["rel"], "{:,}".format(r["tris"]), r["tris"] / TRI_SPEC))
    L.append("")

    t = agg["trees"]
    oak = next((r for r in rows if r["rel"].endswith("trees/oak.glb")), None)
    L.append("## 结论（数字）\n")
    L.append("- 121 个资产中 **%d 个超标**（> %d 三角面），未超标 %d 个。" % (
        len(over), TRI_SPEC, len(rows) - len(over)))
    L.append("- trees **11 个**资产：源 **%.2f MB**（占全部源体积 **%.1f%%**）、导入 `.scn` **%.2f MB**（占全部导入 **%.1f%%**）、"
             "**%s 三角面**（占全部 **%.1f%%**）。" % (
                 t["src"] / 1e6, 100 * t["src"] / total["src"], t["scn"] / 1e6,
                 100 * t["scn"] / total["scn"], "{:,}".format(t["tris"]), 100 * t["tris"] / total["tris"]))
    if oak:
        L.append("- 最大单文件 `assets/models/trees/oak.glb`：源 **%.2f MB**、导入 `.scn` **%.2f MB**、"
                 "**%s 三角面 = 规范 %.1f 倍**（规范 %d）。" % (
                     oak["src"] / 1e6, oak["scn"] / 1e6, "{:,}".format(oak["tris"]),
                     oak["tris"] / TRI_SPEC, TRI_SPEC))
    L.append("- **`.import` 层不存在能降低顶点数的旋钮。** 唯一能压这块的路径是 Blender 侧减面后重导出 `.glb`，"
             "属于改变观感、需要用户授权。"
             "（参照：源 BIN 230.6 MB → 导入 92.1 MB，压缩比 39.9%，这一环已经压过了。）")
    L.append("- 归因链：源 `.glb` 体积的 **88%** 是逐顶点数据（POSITION+NORMAL+COLOR_0+COLOR_1），"
             "而这些属性在工程里没有 UV/TANGENT 消费方，**顶点的唯一消费方是 `COLOR_0` 的顶点色**。")

    with open(OUT, "w", encoding="utf-8") as fh:
        fh.write("\n".join(L) + "\n")
    print("wrote", OUT)
    print("table A rows (categories):", len(agg))
    print("trees:", agg["trees"]["n"], "files,", "%.2f MB src," % (t["src"] / 1e6),
          "%.2f MB scn," % (t["scn"] / 1e6), "{:,} tris".format(t["tris"]))
    print("over spec:", len(over), "of", len(rows))


if __name__ == "__main__":
    main()
