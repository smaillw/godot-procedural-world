#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
P1/T2 顶点冗余与着色方式全量报告 —— 只读 .glb，不调用 Godot。

对全部 121 个 .glb 的每个 primitive 统计：
  - accessor 顶点数（实际存储）vs 唯一位置数（几何上真正需要的）→ 冗余倍数
  - flat shading 比例（三角形 3 个法线是否全同，抽前 N 个三角形）
  - POSITION / NORMAL / COLOR_0 / INDICES 字节，以及 COLOR_0 的 componentType
汇总出「哪些字节是冗余、哪些字节是可选精度」两类可回收量：
  A. 顶点冗余（源于逐面法线 = flat shading）→ 需要改着色方式，会改观感，仅报告
  B. COLOR_0 用 FLOAT VEC3 (12 B/顶点) 存储 → 降到 UNSIGNED_BYTE VEC4 normalized (4 B/顶点)
     视觉上 8bit 顶点色噪声基本不可辨；但需要改写 .glb 本体（未授权，仅报告）

用法：python tools/p1_duplication_report.py [--samples 2000] [--json 输出路径]
"""
import argparse
import collections
import json
import os
import re
import struct
import sys

PROJECT = r"D:\游戏\建模\godot"
MODELS = os.path.join(PROJECT, "assets", "models")
OUT_JSON = r"D:\deepseek\_p1\art\duplication_report.json"

COMPONENT = {5120: ("BYTE", 1), 5121: ("UNSIGNED_BYTE", 1), 5122: ("SHORT", 2),
             5123: ("UNSIGNED_SHORT", 2), 5125: ("UNSIGNED_INT", 4), 5126: ("FLOAT", 4)}
NUMCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16}
FMT = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}


def load_glb(path):
    with open(path, "rb") as fh:
        magic, ver, total = struct.unpack("<III", fh.read(12))
        if magic != 0x46546C67:
            raise ValueError("not glb")
        clen, ctype = struct.unpack("<II", fh.read(8))
        js = json.loads(fh.read(clen).decode("utf-8"))
        blen, btype = struct.unpack("<II", fh.read(8))
        binbuf = fh.read(blen) if btype == 0x004E4942 else b""
    return js, binbuf


def accessor_bytes(g, idx):
    a = g["accessors"][idx]
    return COMPONENT[a["componentType"]][1] * NUMCOMP[a["type"]] * a["count"]


def read_flat(g, binbuf, idx, want=3):
    """流式读取 accessor，返回 list[tuple]（全部元素）。"""
    a = g["accessors"][idx]
    ncomp = NUMCOMP[a["type"]]
    ctype = a["componentType"]
    if "bufferView" not in a:
        return [(0.0,) * ncomp] * a["count"]
    bv = g["bufferViews"][a["bufferView"]]
    base = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    stride = bv.get("byteStride") or (ncomp * COMPONENT[ctype][1])
    f = FMT[ctype]
    out = []
    for i in range(a["count"]):
        out.append(struct.unpack_from("<" + f * ncomp, binbuf, base + i * stride))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--samples", type=int, default=2000, help="每个 primitive 抽多少三角形判 flat")
    ap.add_argument("--json", default=OUT_JSON)
    args = ap.parse_args()

    glbs = []
    for cat in sorted(os.listdir(MODELS)):
        d = os.path.join(MODELS, cat)
        if not os.path.isdir(d):
            continue
        for fn in sorted(os.listdir(d)):
            if fn.lower().endswith(".glb"):
                glbs.append((cat, os.path.join(d, fn)))

    per = {}
    agg = collections.defaultdict(lambda: dict(n=0, glb=0, acc_verts=0, uniq=0, tris=0,
                                               pos=0, nor=0, col=0, idx=0,
                                               col_float=0, col_ubyte=0, col_other=0,
                                               flat_tri=0, tested_tri=0, prims=0))
    tot = dict(n=0, glb=0, acc_verts=0, uniq=0, tris=0, pos=0, nor=0, col=0, idx=0,
               col_float=0, col_ubyte=0, col_other=0, flat_tri=0, tested_tri=0, prims=0)

    for cat, path in glbs:
        rel = os.path.relpath(path, PROJECT).replace("\\", "/")
        try:
            g, binbuf = load_glb(path)
        except Exception as exc:
            print("SKIP %s: %s" % (rel, exc))
            continue
        rec = dict(n=1, glb=os.path.getsize(path), glb_bytes=os.path.getsize(path), acc_verts=0, uniq=0, tris=0, pos=0,
                   nor=0, col=0, idx=0, col_float=0, col_ubyte=0, col_other=0,
                   flat_tri=0, tested_tri=0, prims=0)
        for mesh in g.get("meshes", []):
            for p in mesh.get("primitives", []):
                attrs = p.get("attributes", {})
                if "POSITION" not in attrs:
                    continue
                rec["prims"] += 1
                npos = g["accessors"][attrs["POSITION"]]["count"]
                rec["acc_verts"] += npos
                rec["pos"] += accessor_bytes(g, attrs["POSITION"])
                if "NORMAL" in attrs:
                    rec["nor"] += accessor_bytes(g, attrs["NORMAL"])
                if "COLOR_0" in attrs:
                    rec["col"] += accessor_bytes(g, attrs["COLOR_0"])
                    ct = g["accessors"][attrs["COLOR_0"]]["componentType"]
                    if ct == 5126:
                        rec["col_float"] += npos
                    elif ct == 5121:
                        rec["col_ubyte"] += npos
                    else:
                        rec["col_other"] += npos
                ntri = 0
                if "indices" in p:
                    ia = g["accessors"][p["indices"]]
                    ntri = ia["count"] // 3
                    rec["idx"] += accessor_bytes(g, p["indices"])
                else:
                    ntri = npos // 3
                rec["tris"] += ntri

                # 唯一位置数
                pos = read_flat(g, binbuf, attrs["POSITION"])
                rec["uniq"] += len(set(pos))

                # flat 判定（抽样）
                if "NORMAL" in attrs and ntri > 0:
                    take = min(args.samples, ntri)
                    if "indices" in p:
                        ia = g["accessors"][p["indices"]]
                        nb = COMPONENT[ia["componentType"]][1]
                        bv = g["bufferViews"][ia["bufferView"]]
                        ibase = bv.get("byteOffset", 0) + ia.get("byteOffset", 0)
                        istride = bv.get("byteStride") or nb
                        fi = FMT[ia["componentType"]]
                        tri_idx = []
                        for t in range(take):
                            tri_idx.append(struct.unpack_from("<" + fi * 3, binbuf,
                                                              ibase + t * 3 * istride))
                    else:
                        tri_idx = [(3 * t, 3 * t + 1, 3 * t + 2) for t in range(take)]
                    nor = read_flat(g, binbuf, attrs["NORMAL"])
                    same = 0
                    for (a0, a1, a2) in tri_idx:
                        try:
                            n0, n1, n2 = nor[a0], nor[a1], nor[a2]
                        except IndexError:
                            break
                        if (_c(n0, n1) and _c(n1, n2)):
                            same += 1
                    rec["flat_tri"] += same
                    rec["tested_tri"] += len(tri_idx)
        per[rel] = rec
        for d in (agg[cat], tot):
            for k in ("n", "glb", "acc_verts", "uniq", "tris", "pos", "nor", "col", "idx",
                      "col_float", "col_ubyte", "col_other", "flat_tri", "tested_tri", "prims"):
                d[k] += rec[k]
        print("  %-52s acc=%-8d uniq=%-7d dup=%.2fx tris=%-7d flat=%.1f%%" % (
            rel, rec["acc_verts"], rec["uniq"],
            rec["acc_verts"] / rec["uniq"] if rec["uniq"] else 0, rec["tris"],
            100.0 * rec["flat_tri"] / rec["tested_tri"] if rec["tested_tri"] else 0))

    res = dict(per_asset=per, per_category=dict(agg), totals=tot)
    with open(args.json, "w", encoding="utf-8") as fh:
        json.dump(res, fh, ensure_ascii=False, indent=1)

    pv = tot["pos"] + tot["nor"] + tot["col"] + tot["idx"]
    print("\n================ 全工程汇总 ================")
    print("资产数                      %d" % tot["n"])
    print("primitive 数                %d" % tot["prims"])
    print("accessor 顶点总数           %s" % f"{tot['acc_verts']:,}")
    print("唯一位置总数                %s" % f"{tot['uniq']:,}")
    print("顶点冗余倍数                %.3fx" % (tot["acc_verts"] / tot["uniq"]))
    print("三角形总数                  %s" % f"{tot['tris']:,}")
    print("flat shading 采样比例       %.2f%%  (%s/%s 三角形)" % (
        100.0 * tot["flat_tri"] / tot["tested_tri"], f"{tot['flat_tri']:,}", f"{tot['tested_tri']:,}"))
    print("\n-- 逐属性字节 --")
    for k, label in (("pos", "POSITION"), ("nor", "NORMAL"), ("col", "COLOR_0"), ("idx", "INDICES")):
        print("  %-9s %12d B  %7.2f MB  %5.1f%%" % (label, tot[k], tot[k] / 1e6,
                                                     100.0 * tot[k] / pv))
    print("  %-9s %12d B  %7.2f MB  100.0%%" % ("合计", pv, pv / 1e6))
    print("\n-- COLOR_0 componentType 分布（顶点数）--")
    print("  FLOAT VEC3  12 B/顶点 : %s 顶点 → %d B (%.2f MB)" % (
        f"{tot['col_float']:,}", tot["col_float"] * 12, tot["col_float"] * 12 / 1e6))
    print("  UNSIGNED_BYTE          : %s 顶点" % f"{tot['col_ubyte']:,}")
    print("  其它                   : %s 顶点" % f"{tot['col_other']:,}")
    if tot["col_float"]:
        save = tot["col_float"] * 12 - tot["col_float"] * 4
        print("  → 若 FLOAT VEC3 降为 UNSIGNED_BYTE VEC4 normalized：节省 %d B (%.2f MB)，占源 BIN %.1f%%" % (
            save, save / 1e6, 100.0 * save / pv))
    if tot["uniq"] and tot["acc_verts"]:
        # 若改为 smooth+indexed：顶点数 = uniq，索引数不变
        smooth_pv = tot["uniq"] * (12 + 12 + 12) + tot["idx"]
        print("\n-- 假设改为 smooth shading + 索引共享（会改观感，仅量化上限）--")
        print("  逐顶点字节 %.2f MB → %.2f MB（降至 %.1f%%），减少 %.2f MB" % (
            pv / 1e6, smooth_pv / 1e6, 100.0 * smooth_pv / pv, (pv - smooth_pv) / 1e6))
    print("\nJSON → %s" % args.json)


def _c(x, y, eps=1e-6):
    return abs(x[0] - y[0]) < eps and abs(x[1] - y[1]) < eps and abs(x[2] - y[2]) < eps


if __name__ == "__main__":
    main()
