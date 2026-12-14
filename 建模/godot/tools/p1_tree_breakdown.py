#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
P1/T2 树几何解剖器 —— 只读解析 .glb 的 JSON chunk，不调用 Godot，不修改任何文件。

回答「oak 的 396,512 三角面到底分布在哪」：
  对每个树变体，按 mesh / primitive 拆出 顶点数、三角面数、材质名、属性集，
  用来区分「树干/枝干」与「叶片」各占多少，以及叶片是实体几何还是 alpha 卡片
  （本工程零贴图，所以不可能是 alpha 卡片 —— 这个脚本给出量化证据）。

输出：
  D:\\deepseek\\_p1\\art\\tree_breakdown.json
  D:\\deepseek\\_p1\\art\\tree_breakdown.md
"""
import os
import re
import json
import struct
import collections

PROJECT = r"D:\游戏\建模\godot"
TREES = os.path.join(PROJECT, "assets", "models", "trees")
OUT_JSON = r"D:\deepseek\_p1\art\tree_breakdown.json"
OUT_MD = r"D:\deepseek\_p1\art\tree_breakdown.md"

COMPONENT = {5120: ("BYTE", 1), 5121: ("UNSIGNED_BYTE", 1), 5122: ("SHORT", 2),
             5123: ("UNSIGNED_SHORT", 2), 5125: ("UNSIGNED_INT", 4), 5126: ("FLOAT", 4)}
NUMCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16}
MODE_TRIANGLES = 4


def read_glb_json(path):
    """返回 (json_chunk, bin_length)。只读头 + JSON chunk，不碰 BIN。"""
    with open(path, "rb") as fh:
        magic, ver, total = struct.unpack("<III", fh.read(12))
        assert magic == 0x46546C67, path  # 'glTF'
        clen, ctype = struct.unpack("<II", fh.read(8))
        assert ctype == 0x4E4F534A  # 'JSON'
        js = json.loads(fh.read(clen).decode("utf-8"))
        bin_len = 0
        rest = fh.read(8)
        if len(rest) == 8:
            blen, btype = struct.unpack("<II", rest)
            if btype == 0x004E4942:  # 'BIN'
                bin_len = blen
    return js, bin_len


def accessor_meta(g, idx):
    a = g["accessors"][idx]
    return a.get("count", 0), a.get("type", "?"), a.get("componentType", 0)


def main():
    results = {}
    for name in sorted(os.listdir(TREES)):
        if not name.endswith(".glb"):
            continue
        path = os.path.join(TREES, name)
        g, bin_len = read_glb_json(path)
        materials = [m.get("name", "mat%d" % i) for i, m in enumerate(g.get("materials", []))]
        prims = []
        for mi, mesh in enumerate(g.get("meshes", [])):
            mesh_name = mesh.get("name", "mesh%d" % mi)
            for pi, p in enumerate(mesh.get("primitives", [])):
                attrs = p.get("attributes", {})
                vcount, _, _ = accessor_meta(g, attrs["POSITION"]) if "POSITION" in attrs else (0, "?", 0)
                if "indices" in p:
                    icount, _, _ = accessor_meta(g, p["indices"])
                else:
                    icount = vcount
                mode = p.get("mode", MODE_TRIANGLES)
                tris = icount // 3 if mode == MODE_TRIANGLES else 0
                mat = materials[p["material"]] if "material" in p and p["material"] < len(materials) else "(none)"
                prims.append(dict(mesh=mesh_name, prim=pi, verts=vcount, tris=tris,
                                  indices=icount, mode=mode, material=mat,
                                  attrs=sorted(attrs.keys())))
        # 按材质归并（树干材质 vs 叶片材质）
        by_mat = collections.defaultdict(lambda: dict(prims=0, verts=0, tris=0))
        for p in prims:
            b = by_mat[p["material"]]
            b["prims"] += 1
            b["verts"] += p["verts"]
            b["tris"] += p["tris"]
        results[name] = dict(
            file_bytes=os.path.getsize(path),
            bin_bytes=bin_len,
            meshes=len(g.get("meshes", [])),
            nodes=len(g.get("nodes", [])),
            materials=materials,
            material_count=len(materials),
            prim_count=len(prims),
            images=len(g.get("images", [])),
            textures=len(g.get("textures", [])),
            animations=len(g.get("animations", [])),
            total_verts=sum(p["verts"] for p in prims),
            total_tris=sum(p["tris"] for p in prims),
            by_material={k: v for k, v in sorted(by_mat.items(), key=lambda kv: -kv[1]["tris"])},
            prims=prims,
        )
    with open(OUT_JSON, "w", encoding="utf-8") as fh:
        json.dump(results, fh, ensure_ascii=False, indent=1)

    L = ["# 树几何解剖（oak 的 396,512 三角面在哪）\n",
         "由 `tools/p1_tree_breakdown.py` 只读解析 `.glb` JSON chunk 生成。\n",
         "## 表 D  每个树变体：网格/材质/几何分布\n",
         "| 变体 | 源 (MB) | BIN (MB) | meshes | nodes | 材质数 | 顶点 | 三角面 | 按材质拆分（三角面） |",
         "|---|---:|---:|---:|---:|---:|---:|---:|---|"]
    tot_v = tot_t = 0
    for name, r in sorted(results.items(), key=lambda kv: -kv[1]["total_tris"]):
        tot_v += r["total_verts"]
        tot_t += r["total_tris"]
        split = " / ".join("%s=**%s**" % (k, "{:,}".format(v["tris"]))
                           for k, v in list(r["by_material"].items())[:6])
        L.append("| `%s` | %.2f | %.2f | %d | %d | %d | %s | **%s** | %s |" % (
            name, r["file_bytes"] / 1e6, r["bin_bytes"] / 1e6, r["meshes"], r["nodes"],
            r["material_count"], "{:,}".format(r["total_verts"]), "{:,}".format(r["total_tris"]), split))
    L.append("| **合计** | | | | | | **%s** | **%s** | |" % ("{:,}".format(tot_v), "{:,}".format(tot_t)))
    L.append("")
    L.append("## 表 E  每个 primitive 明细（材质 / 属性 / 三角面）\n")
    for name, r in sorted(results.items(), key=lambda kv: -kv[1]["total_tris"]):
        L.append("### `%s` — %s 三角面 / %s 顶点 / %d 个 primitive / %d 个材质\n" % (
            name, "{:,}".format(r["total_tris"]), "{:,}".format(r["total_verts"]), r["prim_count"], r["material_count"]))
        L.append("| mesh | prim | 材质 | 顶点 | 三角面 | mode | 属性 |")
        L.append("|---|---:|---|---:|---:|---:|---|")
        for p in r["prims"]:
            L.append("| %s | %d | %s | %s | %s | %d | %s |" % (
                p["mesh"], p["prim"], p["material"], "{:,}".format(p["verts"]),
                "{:,}".format(p["tris"]), p["mode"], ",".join(p["attrs"])))
        L.append("")
    with open(OUT_MD, "w", encoding="utf-8") as fh:
        fh.write("\n".join(L) + "\n")
    print("wrote", OUT_JSON)
    print("wrote", OUT_MD)
    for name, r in sorted(results.items(), key=lambda kv: -kv[1]["total_tris"]):
        matsplit = ", ".join("%s=%s" % (k, "{:,}".format(v["tris"])) for k, v in r["by_material"].items())
        print("%-14s tris=%-9s verts=%-9s meshes=%d prims=%d mats=%d images=%d anim=%d  [%s]" % (
            name, "{:,}".format(r["total_tris"]), "{:,}".format(r["total_verts"]),
            r["meshes"], r["prim_count"], r["material_count"], r["images"], r["animations"], matsplit))


if __name__ == "__main__":
    main()
