#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Vertex-budget + cache-hygiene audit. READ-ONLY.

1. For every .glb: per-semantic accessor bytes and vertex counts, animations,
   material texture references, extensions. Tells us WHERE the geometry bytes go.
2. Cross-references every *.glb.import dest_files against the real contents of
   .godot/imported to find orphan (stale) import artifacts.
3. Per-asset source .glb bytes vs imported .scn bytes.
"""
import json, os, struct, collections, glob, re

ROOT = r"D:\游戏\建模\godot"
SEP = os.sep

SEM_ORDER = ["POSITION", "NORMAL", "TANGENT", "TEXCOORD_0", "TEXCOORD_1",
             "COLOR_0", "COLOR_1", "JOINTS_0", "WEIGHTS_0"]


def parse_glb_full(path):
    with open(path, "rb") as fh:
        data = fh.read()
    if len(data) < 12:
        return None
    magic, ver, total = struct.unpack("<III", data[:12])
    if magic != 0x46546C67:
        return None
    off, js = 12, None
    while off + 8 <= len(data):
        clen, ctype = struct.unpack("<II", data[off:off + 8])
        if ctype == 0x4E4F534A and js is None:
            js = data[off + 8:off + 8 + clen]
        off += 8 + clen
    if js is None:
        return None
    return json.loads(js.decode("utf-8", errors="replace"))


def main():
    # ---- 1. glb vertex budget
    glbs = []
    for dp, dn, fn in os.walk(ROOT):
        if SEP + ".godot" in dp:
            continue
        for f in fn:
            if f.lower().endswith(".glb"):
                glbs.append(os.path.join(dp, f))
    glbs.sort()

    per_asset = {}
    cat = collections.defaultdict(lambda: collections.Counter())
    grand = collections.Counter()
    for p in glbs:
        g = parse_glb_full(p)
        rel = os.path.relpath(p, ROOT).replace("\\", "/")
        if g is None:
            per_asset[rel] = {"err": "unparsable"}
            continue
        accs = g.get("accessors", [])
        bvs = g.get("bufferViews", [])
        sem_bytes = collections.Counter()
        sem_verts = collections.Counter()
        total_v = 0
        prims = 0
        for m in g.get("meshes", []):
            for pr in m.get("primitives", []):
                prims += 1
                for sem, ai in (pr.get("attributes") or {}).items():
                    if 0 <= ai < len(accs):
                        a = accs[ai]
                        cnt = a.get("count", 0)
                        bv = a.get("bufferView")
                        blen = bvs[bv].get("byteLength", 0) if bv is not None and bv < len(bvs) else 0
                        sem_bytes[sem] += blen
                        sem_verts[sem] += cnt
                        if sem == "POSITION":
                            total_v += cnt
                idx = pr.get("indices")
                if idx is not None and 0 <= idx < len(accs):
                    a = accs[idx]
                    bv = a.get("bufferView")
                    blen = bvs[bv].get("byteLength", 0) if bv is not None and bv < len(bvs) else 0
                    sem_bytes["INDICES"] += blen
        anims = len(g.get("animations", []))
        imgs = len(g.get("images", []))
        mats = g.get("materials", [])
        textured = 0
        for mm in mats:
            for k in ("pbrMetallicRoughness", "normalTexture", "occlusionTexture",
                      "emissiveTexture"):
                v = mm.get(k)
                if k == "pbrMetallicRoughness":
                    if isinstance(v, dict) and "baseColorTexture" in v:
                        textured += 1
                elif isinstance(v, dict):
                    textured += 1
        per_asset[rel] = {
            "glb_bytes": os.path.getsize(p),
            "verts": total_v, "prims": prims, "meshes": len(g.get("meshes", [])),
            "animations": anims, "images": imgs, "materials": len(mats),
            "textured_mats": textured,
            "extensionsUsed": g.get("extensionsUsed", []),
            "sem_bytes": dict(sem_bytes), "sem_verts": dict(sem_verts),
        }
        c = rel.split("/")[2] if rel.startswith("assets/") else rel.split("/")[0]
        for k, v in sem_bytes.items():
            cat[c][k] += v
        cat[c]["verts"] += total_v
        cat[c]["glb"] += os.path.getsize(p)
        grand.update(sem_bytes)
        grand["verts"] += total_v
        grand["glb"] += os.path.getsize(p)

    print("=== geometry byte budget: total BIN accounted (MB) ===")
    tot = sum(v for k, v in grand.items() if k != "verts" and k != "glb")
    for k in SEM_ORDER + ["INDICES"]:
        if grand.get(k):
            print("  %-12s %10.2f MB  %5.1f%%" % (k, grand[k] / 1e6, 100.0 * grand[k] / tot))
    print("  %-12s %10d verts" % ("(vertices)", grand["verts"]))
    print("  %-12s %10.2f MB glb source" % ("(glb)", grand["glb"] / 1e6))
    print("\n=== per-category geometry (MB) ===")
    print("%-12s %7s %8s %8s %8s %8s %8s" % ("cat", "verts", "POSITION", "NORMAL",
                                              "TANGENT", "COLOR_0", "INDICES"))
    for c in sorted(cat):
        d = cat[c]
        print("%-12s %7d %8.2f %8.2f %8.2f %8.2f %8.2f" % (
            c, d["verts"], d["POSITION"] / 1e6, d["NORMAL"] / 1e6,
            d["TANGENT"] / 1e6, d["COLOR_0"] / 1e6, d["INDICES"] / 1e6))

    print("\n=== animations / images / textured materials ===")
    an = sum(1 for v in per_asset.values() if v.get("animations"))
    im = sum(1 for v in per_asset.values() if v.get("images"))
    tm = sum(1 for v in per_asset.values() if v.get("textured_mats"))
    print("assets with animations=%d  with images=%d  with textured materials=%d of %d"
          % (an, im, tm, len(per_asset)))
    ext = collections.Counter()
    for v in per_asset.values():
        for e in v.get("extensionsUsed", []) or []:
            ext[e] += 1
    print("extensionsUsed:", dict(ext))

    # ---- 2. orphan cache detection
    imported_dir = os.path.join(ROOT, ".godot", "imported")
    existing = set()
    for f in os.listdir(imported_dir):
        existing.add(f)
    referenced = set()
    imports = glob.glob(os.path.join(ROOT, "**", "*.import"), recursive=True)
    for ip in imports:
        if SEP + ".godot" + SEP in ip:
            continue
        with open(ip, "r", encoding="utf-8", errors="replace") as fh:
            txt = fh.read()
        for m in re.finditer(r"res://\.godot/imported/([^\"\]]+)", txt):
            referenced.add(m.group(1))
    orphans = sorted(existing - referenced)
    print("\n=== .godot/imported hygiene ===")
    print("files on disk=%d referenced by .import=%d orphans=%d"
          % (len(existing), len(referenced), len(orphans)))
    ob = 0
    for o in orphans:
        fp = os.path.join(imported_dir, o)
        try:
            ob += os.path.getsize(fp)
        except OSError:
            pass
    print("orphan bytes = %.2f MB" % (ob / 1e6))
    for o in orphans:
        fp = os.path.join(imported_dir, o)
        try:
            print("  %8.2f MB  %s" % (os.path.getsize(fp) / 1e6, o))
        except OSError:
            print("  (missing)  %s" % o)

    # also: which .import dest files are MISSING on disk
    missing = sorted(referenced - existing)
    print("referenced-but-missing=%d" % len(missing))
    for m in missing[:20]:
        print("  MISSING %s" % m)

    # ---- 3. per-asset glb vs scn
    g2s = {}
    for ip in imports:
        if SEP + ".godot" + SEP in ip or not ip.endswith(".glb.import"):
            continue
        with open(ip, "r", encoding="utf-8", errors="replace") as fh:
            txt = fh.read()
        dest = re.search(r'dest_files=\["res://\.godot/imported/([^"]+)"\]', txt)
        src = os.path.relpath(ip[:-len(".import")], ROOT).replace("\\", "/")
        if dest:
            dp = os.path.join(imported_dir, dest.group(1))
            try:
                sz = os.path.getsize(dp)
            except OSError:
                sz = None
            g2s[src] = {"scn": sz, "scn_name": dest.group(1),
                        "glb": os.path.getsize(os.path.join(ROOT, src.replace("/", SEP)))}
    tot_g = sum(v["glb"] for v in g2s.values())
    tot_s = sum(v["scn"] or 0 for v in g2s.values())
    print("\n=== source .glb vs current imported .scn ===")
    print("assets=%d  glb=%.2f MB  scn=%.2f MB  ratio=%.1f%%"
          % (len(g2s), tot_g / 1e6, tot_s / 1e6, 100.0 * tot_s / tot_g))
    worst = sorted(g2s.items(), key=lambda x: -(x[1]["scn"] or 0))[:12]
    print("%-46s %8s %8s %7s" % ("asset", "glb MB", "scn MB", "scn/glb"))
    for k, v in worst:
        r = (v["scn"] / v["glb"]) if v["scn"] else 0
        print("%-46s %8.2f %8.2f %6.0f%%" % (k, v["glb"] / 1e6, (v["scn"] or 0) / 1e6, r * 100))

    out = {"per_asset": per_asset,
           "cat_geometry": {k: dict(v) for k, v in cat.items()},
           "grand": dict(grand),
           "orphans": [{"name": o, "bytes": os.path.getsize(os.path.join(imported_dir, o))}
                       for o in orphans if os.path.exists(os.path.join(imported_dir, o))],
           "orphan_bytes": ob,
           "glb_to_scn": g2s}
    op = r"D:\deepseek\_p1\art\vertex_budget.json"
    with open(op, "w", encoding="utf-8") as fh:
        json.dump(out, fh, ensure_ascii=False, indent=1, sort_keys=True)
    print("\nwrote", op)


if __name__ == "__main__":
    main()
