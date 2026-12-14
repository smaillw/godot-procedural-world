#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
P1/T2 顶点重复度 / 着色方式探针 —— 只读 .glb 的 JSON + BIN chunk，不调用 Godot。

回答「源 .glb 里 88% 的字节是逐顶点数据，那这些顶点有没有被白白重复」：
  1. POSITION / NORMAL / COLOR_0 的 accessor count 与 componentType（决定每顶点字节数）
  2. 每个 primitive 的 index count 与「唯一位置数」的比 → 顶点重复倍数
  3. 同一个三角形内 3 个 NORMAL 是否完全相同 → 判定 flat shading（逐面法线，必然复制顶点）
  4. 同一个三角形内 3 个 COLOR_0 是否完全相同
  5. 三角形之间的 NORMAL 是否相同 → 判定同一四边形被拆成两个三角形

用法：
  python tools/p1_normal_probe.py [--file <glb 路径>] [--prim <材质名子串>] [--tris N]
默认：oak.glb 里 GT_Bark 那个 primitive，采样前 20000 个三角形。
"""
import argparse
import collections
import json
import os
import struct
import sys

PROJECT = r"D:\游戏\建模\godot"
DEFAULT_FILE = os.path.join(PROJECT, "assets", "models", "trees", "oak.glb")

COMPONENT = {5120: ("BYTE", 1), 5121: ("UNSIGNED_BYTE", 1), 5122: ("SHORT", 2),
             5123: ("UNSIGNED_SHORT", 2), 5125: ("UNSIGNED_INT", 4), 5126: ("FLOAT", 4)}
NUMCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16}
STRUCT_FMT = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}


def load_glb(path):
    with open(path, "rb") as fh:
        magic, ver, total = struct.unpack("<III", fh.read(12))
        if magic != 0x46546C67:
            raise SystemExit("不是 GLB: %s" % path)
        clen, ctype = struct.unpack("<II", fh.read(8))
        js = json.loads(fh.read(clen).decode("utf-8"))
        blen, btype = struct.unpack("<II", fh.read(8))
        if btype != 0x004E4942:
            raise SystemExit("第二个 chunk 不是 BIN: %s" % path)
        binbuf = fh.read(blen)
    return js, binbuf


def read_accessor(g, binbuf, idx, limit=None):
    """返回该 accessor 的元素列表（每个元素是 tuple）；支持 byteStride。"""
    a = g["accessors"][idx]
    n = a["count"] if limit is None else min(a["count"], limit)
    ncomp = NUMCOMP[a["type"]]
    ctype = a["componentType"]
    fmt = STRUCT_FMT[ctype]
    if "bufferView" not in a:
        return [(0,) * ncomp] * n, a
    bv = g["bufferViews"][a["bufferView"]]
    base = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    stride = bv.get("byteStride") or (ncomp * COMPONENT[ctype][1])
    out = []
    for i in range(n):
        off = base + i * stride
        vals = struct.unpack_from("<" + fmt * ncomp, binbuf, off)
        out.append(vals)
    return out, a


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--file", default=DEFAULT_FILE)
    ap.add_argument("--prim", default="GT_Bark", help="材质名子串，定位要分析的 primitive")
    ap.add_argument("--tris", type=int, default=20000, help="采样多少三角形做着色判定")
    args = ap.parse_args()

    g, binbuf = load_glb(args.file)
    mats = [m.get("name", "mat%d" % i) for i, m in enumerate(g.get("materials", []))]
    print("FILE %s  (%d bytes, BIN %d bytes)" % (args.file, os.path.getsize(args.file), len(binbuf)))

    target = None
    for mi, mesh in enumerate(g.get("meshes", [])):
        for pi, p in enumerate(mesh.get("primitives", [])):
            mn = mats[p["material"]] if "material" in p and p["material"] < len(mats) else "(none)"
            if args.prim in mn:
                target = (mesh.get("name", "mesh%d" % mi), pi, p, mn)
                break
        if target:
            break
    if not target:
        print("PRIM_NOT_FOUND %r" % args.prim)
        sys.exit(2)
    mesh_name, pi, p, mat_name = target
    print("PRIM  mesh=%s prim=%d material=%s" % (mesh_name, pi, mat_name))

    attrs = p["attributes"]
    print("\n-- accessor 概况 --")
    for key in sorted(attrs):
        a = g["accessors"][attrs[key]]
        b = COMPONENT[a["componentType"]][1] * NUMCOMP[a["type"]]
        print("  %-12s count=%-9d type=%-6s comp=%-14s bytes/vert=%-3d total=%d B (%.2f MB)" % (
            key, a["count"], a["type"], COMPONENT[a["componentType"]][0], b,
            a["count"] * b, a["count"] * b / 1e6))
    n_idx = 0
    if "indices" in p:
        ia = g["accessors"][p["indices"]]
        n_idx = ia["count"]
        print("  %-12s count=%-9d type=%-6s comp=%-14s" % (
            "INDICES", n_idx, ia["type"], COMPONENT[ia["componentType"]][0]))
        print("  → 三角形数 = %d ; 位置 accessor 有 %d 个顶点 → 每三角形摊到 %.2f 个顶点" % (
            n_idx // 3, attrs.get("POSITION") and g["accessors"][attrs["POSITION"]]["count"] or 0,
            0 if not n_idx else
            (g["accessors"][attrs["POSITION"]]["count"]) / (n_idx / 3.0)))
    else:
        print("  INDICES 无（非索引图元）")

    # 读取索引与属性
    if "indices" in p:
        idx, _ = read_accessor(g, binbuf, p["indices"], limit=args.tris * 3)
    else:
        idx = [(i,) for i in range(args.tris * 3)]
    pos, _ = read_accessor(g, binbuf, attrs["POSITION"])
    nor = None
    if "NORMAL" in attrs:
        nor, _ = read_accessor(g, binbuf, attrs["NORMAL"])
    col = None
    col_comp = None
    if "COLOR_0" in attrs:
        col, ca = read_accessor(g, binbuf, attrs["COLOR_0"])
        col_comp = COMPONENT[ca["componentType"]][0]

    # 唯一位置数
    uniq = len(set(pos))
    print("\n-- 顶点重复度 --")
    print("  POSITION accessor count = %d" % len(pos))
    print("  唯一位置数             = %d" % uniq)
    print("  重复倍数               = %.3fx" % (len(pos) / float(uniq) if uniq else 0))

    if nor is None:
        print("\n-- 无法判定着色方式：没有 NORMAL --")
        return
    print("\n-- 三角形内法线一致性（判定 flat / smooth shading）--")
    same_n = 0
    same_c = 0
    tris = 0
    for t in range(min(args.tris, len(idx) // 3)):
        a0, a1, a2 = idx[3 * t][0], idx[3 * t + 1][0], idx[3 * t + 2][0]
        n0, n1, n2 = nor[a0], nor[a1], nor[a2]
        tris += 1
        if _close3(n0, n1) and _close3(n1, n2):
            same_n += 1
        if col is not None:
            c0, c1, c2 = col[a0], col[a1], col[a2]
            if _close3(c0[:3], c1[:3]) and _close3(c1[:3], c2[:3]):
                same_c += 1
    print("  采样三角形                 = %d" % tris)
    print("  3 个法线完全相同的三角形   = %d (%.2f%%) → 越高越说明是 flat shading（逐面法线）" % (
        same_n, 100.0 * same_n / tris if tris else 0))
    if col is not None:
        print("  3 个顶点色完全相同的三角形 = %d (%.2f%%) [COLOR_0 comp=%s] → 高说明顶点色是逐顶点写入，不构成额外重复原因" % (
            same_c, 100.0 * same_c / tris if tris else 0, col_comp))

    # 相邻三角形是否共享法线（四边形被拆成两半）
    print("\n-- 相邻三角形法线关系（四边形拆分检验）--")
    pairs = 0
    same_pair = 0
    for t in range(0, min(args.tris, len(idx) // 3) - 1, 2):
        a0, a1, a2 = idx[3 * t][0], idx[3 * t + 1][0], idx[3 * t + 2][0]
        b0 = idx[3 * (t + 1)][0]
        pairs += 1
        if _close3(nor[a0], nor[b0]):
            same_pair += 1
    print("  相邻三角形对             = %d" % pairs)
    print("  首顶点法线相同           = %d (%.2f%%)" % (
        same_pair, 100.0 * same_pair / pairs if pairs else 0))

    print("\n-- 每顶点字节（源 BIN 口径）--")
    tot = 0
    for key in sorted(attrs):
        a = g["accessors"][attrs[key]]
        b = COMPONENT[a["componentType"]][1] * NUMCOMP[a["type"]] * a["count"]
        tot += b
        print("  %-12s %10d B  %.2f MB" % (key, b, b / 1e6))
    if n_idx:
        ia = g["accessors"][p["indices"]]
        b = COMPONENT[ia["componentType"]][1] * ia["count"]
        tot += b
        print("  %-12s %10d B  %.2f MB" % ("INDICES", b, b / 1e6))
    print("  合计每顶点+索引数据      %10d B  %.2f MB" % (tot, tot / 1e6))


def _close3(x, y, eps=1e-6):
    return abs(x[0] - y[0]) < eps and abs(x[1] - y[1]) < eps and abs(x[2] - y[2]) < eps


if __name__ == "__main__":
    main()
