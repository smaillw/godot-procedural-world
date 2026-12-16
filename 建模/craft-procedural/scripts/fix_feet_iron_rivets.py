# -*- coding: utf-8 -*-
"""铁靴鞋头铆钉回贴（2026-12-16）。

背景：四档靴子的生成脚本 `craft_armor_models.py::build_feet` 不在本工作区
（它在 7 槽分支上，只有 patch 在共享目录），铁靴那段铆钉用的是固定 dx：
    for tz, ty, dx in ((0.020, 0.505, 0.055), (0.060, 0.502, 0.056),
                       (0.104, 0.512, 0.057), (0.150, 0.522, 0.048)):
        rivet(b, (x + side * dx, -ty, tz), 0.004, P["accent"])
而鞋壳是逐环收圆的 loft，靠鞋头的两排铆钉落在壳体外侧，成了悬空小方块。

本脚本只做这一处几何修正，且只动「铆钉尺度的孤立块」：
  1. 顶点按 0.5 mm 焊接后取空间连通块（QB 四边形顶点不共享，不焊看不出块）；
  2. 块与块之间用 BVH 最近点距离 ≤ 0.5 mm 建邻接，并查集求连通分量；
  3. 与所有「大块」分量都断开的、且最大边 ≤ 13 mm 的分量 = 悬空铆钉；
  4. 每颗铆钉整块平移到最近鞋面点，再沿法线内嵌 30% 块厚：不旋转、不缩放、
     不改拓扑、不改顶点色；
  5. 重新导出 GLB，并复检孤立分量数。

运行：
  blender -b --factory-startup --python fix_feet_iron_rivets.py -- \
      --in <craft_armor_feet_iron.glb> --out <exports/craft_armor_feet_iron.glb>
"""
import json
import os
import sys

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


SRC = arg("--in")
DST = arg("--out")
REPORT = arg("--report", "")
TOUCH = 0.0005      # 0.5 mm 内算接触
RIVET_MAX = 0.013   # 铆钉尺度上限（本件铆钉 8 mm）
INSET = 0.30        # 内嵌比例：块厚的 30%


def load(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if not objs:
        raise SystemExit("GLB 里没有网格: " + path)
    bpy.context.view_layer.update()
    return objs


def welded_world(objs):
    bm = bmesh.new()
    for o in objs:
        me = o.data.copy()
        me.transform(o.matrix_world)
        bm.from_mesh(me)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=TOUCH)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    return bm


def islands_of(bm):
    seen, out = set(), []
    for v in bm.verts:
        if v.index in seen:
            continue
        stack, comp = [v], []
        seen.add(v.index)
        while stack:
            u = stack.pop()
            comp.append(u)
            for e in u.link_edges:
                w = e.other_vert(u)
                if w.index not in seen:
                    seen.add(w.index)
                    stack.append(w)
        out.append(comp)
    return out


def island_faces(bm, islands):
    owner = {}
    for i, comp in enumerate(islands):
        for v in comp:
            owner[v.index] = i
    out = [[] for _ in islands]
    for f in bm.faces:
        ids = {owner[v.index] for v in f.verts}
        if len(ids) == 1:
            out[ids.pop()].append(tuple(v.index for v in f.verts))
    return out


def bvh_of(comp, faces_idx):
    pos = {v.index: i for i, v in enumerate(comp)}
    verts = [tuple(v.co) for v in comp]
    faces = [tuple(pos[i] for i in f) for f in faces_idx]
    if not faces:
        return None
    return BVHTree.FromPolygons(verts, faces)


def bbox_of(comp):
    pts = [v.co for v in comp]
    return (Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts))),
            Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts))))


def bbox_near(a, b, pad):
    for k in range(3):
        if a[0][k] > b[1][k] + pad or b[0][k] > a[1][k] + pad:
            return False
    return True


def inside(bv, p):
    """射线奇偶判内外：嵌进鞋体的块与鞋面相交，不能只看最近距离。"""
    o = p.copy()
    hits = 0
    for _ in range(16):
        r = bv.ray_cast(o, Vector((1.0, 0.0, 0.0)))
        if r[0] is None:
            break
        hits += 1
        o = r[0] + Vector((1e-5, 0.0, 0.0))
    return hits % 2 == 1


def components(islands, faces):
    n = len(islands)
    parent = list(range(n))

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    boxes = [bbox_of(c) for c in islands]
    bvhs = [bvh_of(islands[i], faces[i]) for i in range(n)]
    pairs = 0
    for i in range(n):
        for j in range(i + 1, n):
            if not bbox_near(boxes[i], boxes[j], TOUCH):
                continue
            pairs += 1
            touch = False
            for src, bv in ((i, bvhs[j]), (j, bvhs[i])):
                if bv is None:
                    continue
                for v in islands[src]:
                    hit = bv.find_nearest(v.co)
                    if hit and hit[3] is not None and hit[3] <= TOUCH:
                        touch = True
                        break
                    if inside(bv, v.co):
                        touch = True
                        break
                if touch:
                    break
            if touch:
                ra, rb = find(i), find(j)
                if ra != rb:
                    parent[ra] = rb
    comps = {}
    for i in range(n):
        comps.setdefault(find(i), []).append(i)
    return comps, pairs


def comp_size(isl, idx):
    return max(max(bbox_of(isl[i])[1] - bbox_of(isl[i])[0]) for i in idx)


def main():
    objs = load(SRC)
    bm = welded_world(objs)
    isl = islands_of(bm)
    faces = island_faces(bm, isl)
    comps, pairs = components(isl, faces)
    print("[components] islands=%d pairs_checked=%d components=%d"
          % (len(isl), pairs, len(comps)))

    bodies, rivets = [], []
    for key, idx in comps.items():
        size = comp_size(isl, idx)
        rec = {"isl": idx, "size": size, "verts": sum(len(isl[i]) for i in idx)}
        (bodies if size > RIVET_MAX else rivets).append(rec)
    print("[fix] body_components=%d rivet_components=%d"
          % (len(bodies), len(rivets)))
    for r in rivets:
        ctr = sum((v.co for i in r["isl"] for v in isl[i]), Vector())
        n = sum(len(isl[i]) for i in r["isl"])
        print("   isolated rivet size=%.4f verts=%d ctr=%s"
              % (r["size"], r["verts"], tuple(round(x, 3) for x in ctr / n)))

    # 鞋体 BVH = 所有大块分量的面
    body_v, body_f, pos = [], [], {}
    for b in bodies:
        for i in b["isl"]:
            for v in isl[i]:
                pos[v.index] = len(body_v)
                body_v.append(tuple(v.co))
            for f in faces[i]:
                body_f.append(tuple(pos[ii] for ii in f))
    bv = BVHTree.FromPolygons(body_v, body_f)
    print("[fix] body_verts=%d body_faces=%d" % (len(body_v), len(body_f)))

    moves = []
    for r in rivets:
        pts = [v.co.copy() for i in r["isl"] for v in isl[i]]
        ctr = sum(pts, Vector()) / len(pts)
        target, normal, _idx, dist = bv.find_nearest(ctr)
        move = target - ctr - normal * (r["size"] * INSET)
        moves.append({"pts": pts, "size": r["size"], "dist": dist,
                      "ctr": ctr, "move": move})
        print("[rivet] size=%.4f gap=%.5f move=%s"
              % (r["size"], dist, tuple(round(x, 4) for x in move)))

    for o in objs:
        mw = o.matrix_world
        mwi = mw.inverted()
        for v in o.data.vertices:
            wp = mw @ v.co
            for r in moves:
                if any((wp - p).length <= 0.00001 for p in r["pts"]):
                    v.co = mwi @ (wp + r["move"])
                    break
        o.data.update()

    os.makedirs(os.path.dirname(os.path.abspath(DST)), exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=DST, export_format="GLB",
                              use_selection=False, export_yup=True)

    objs2 = load(DST)
    bm2 = welded_world(objs2)
    isl2 = islands_of(bm2)
    faces2 = island_faces(bm2, isl2)
    comps2, _ = components(isl2, faces2)
    isolated = [k for k, idx in comps2.items() if comp_size(isl2, idx) <= RIVET_MAX]
    print("[verify] after islands=%d components=%d isolated_small=%d"
          % (len(isl2), len(comps2), len(isolated)))

    if REPORT:
        os.makedirs(os.path.dirname(os.path.abspath(REPORT)), exist_ok=True)
        with open(REPORT, "w", encoding="utf-8") as f:
            json.dump({
                "src": SRC, "dst": DST, "touch": TOUCH, "rivet_max": RIVET_MAX,
                "inset": INSET,
                "before": {"islands": len(isl), "components": len(comps),
                           "body_components": len(bodies),
                           "isolated_rivets": len(rivets),
                           "rivet_sizes": [round(r["size"], 4) for r in rivets]},
                "after": {"islands": len(isl2), "components": len(comps2),
                          "isolated_small": len(isolated)},
                "moves": [{"size": round(m["size"], 4),
                           "gap_before": round(m["dist"], 5),
                           "move": [round(x, 4) for x in m["move"]]} for m in moves],
            }, f, ensure_ascii=False, indent=1)
    print("[done]", DST, os.path.getsize(DST), "bytes")


if __name__ == "__main__":
    main()
