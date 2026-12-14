#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Static art-pipeline audit for the Godot project. READ-ONLY.
- Parses every *.import under the project root (importer type + all [params] keys).
- Parses every .glb container: JSON chunk + BIN chunk, no pixel decoding.
- Extracts embedded image mimeType / bufferView byte size / real resolution from
  PNG, JPEG, WebP, KTX2 headers.
- Reports mesh attribute coverage (TEXCOORD_0 / COLOR_1 / ...), LOD-related import keys.
Outputs JSON to --out and a human table to stdout.
"""
import argparse, base64, json, os, struct, sys, collections

PROJECT = r"D:\游戏\建模\godot"
GLB_MAGIC = 0x46546C67
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942


# ---------------------------------------------------------------- image headers
def png_size(b):
    if len(b) < 24 or b[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    if b[12:16] != b"IHDR":
        return None
    w, h = struct.unpack(">II", b[16:24])
    return w, h

def jpeg_size(b):
    if len(b) < 4 or b[0:2] != b"\xff\xd8":
        return None
    i = 2
    n = len(b)
    while i < n - 9:
        if b[i] != 0xFF:
            i += 1
            continue
        m = b[i + 1]
        if m in (0xD8, 0x01) or 0xD0 <= m <= 0xD7:
            i += 2
            continue
        if i + 4 > n:
            return None
        seglen = struct.unpack(">H", b[i + 2:i + 4])[0]
        if m in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7,
                 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
            if i + 9 > n:
                return None
            h, w = struct.unpack(">HH", b[i + 5:i + 9])
            return w, h
        i += 2 + seglen
    return None

def webp_size(b):
    if len(b) < 30 or b[:4] != b"RIFF" or b[8:12] != b"WEBP":
        return None
    fmt = b[12:16]
    if fmt == b"VP8X":
        w = (b[24] | (b[25] << 8) | (b[26] << 16)) + 1
        h = (b[27] | (b[28] << 8) | (b[29] << 16)) + 1
        return w, h
    if fmt == b"VP8 ":
        return struct.unpack("<HH", b[26:30])
    if fmt == b"VP8L":
        bits = struct.unpack("<I", b[21:25])[0]
        return (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1
    return None

def ktx2_size(b):
    if len(b) < 32 or b[:12] != b"\xabKTX 20\xbb\r\n\x1a\n":
        return None
    w, h = struct.unpack("<II", b[20:28])
    return w, h

def image_size(b, mime):
    for fn in (png_size, jpeg_size, webp_size, ktx2_size):
        try:
            r = fn(b)
        except Exception:
            r = None
        if r:
            return r
    return None


# ---------------------------------------------------------------- import files
def parse_import(path):
    """Return dict: importer, type, params{...}, sections[_subresources raw]."""
    out = {"importer": None, "type": None, "params": {}, "subresources_raw": None,
           "remap": {}, "deps": {}}
    section = None
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            line = raw.rstrip("\n").rstrip("\r")
            s = line.strip()
            if not s:
                continue
            if s.startswith("[") and s.endswith("]"):
                section = s[1:-1]
                continue
            if "=" not in s:
                continue
            k, v = s.split("=", 1)
            k = k.strip()
            v = v.strip()
            if section == "params":
                if k == "_subresources":
                    out["subresources_raw"] = v
                else:
                    out["params"][k] = v
            elif section == "remap":
                out["remap"][k] = v
                if k == "importer":
                    out["importer"] = v
                if k == "type":
                    out["type"] = v
            elif section == "deps":
                out["deps"][k] = v
    return out


# ---------------------------------------------------------------- glb parsing
def parse_glb(path):
    """Return dict with JSON chunk summary; never decodes pixels."""
    res = {"ok": False, "err": None, "bytes": os.path.getsize(path),
           "version": None, "json_bytes": 0, "bin_bytes": 0,
           "images": [], "texcoord0": 0, "color1": 0, "prims": 0,
           "meshes": 0, "materials": 0, "nodes": 0, "surfaces_attrs": {}}
    try:
        with open(path, "rb") as fh:
            data = fh.read()
    except Exception as e:
        res["err"] = "read:%s" % e
        return res
    if len(data) < 12:
        res["err"] = "too-small"
        return res
    magic, ver, total = struct.unpack("<III", data[:12])
    if magic != GLB_MAGIC:
        res["err"] = "bad-magic"
        return res
    res["version"] = ver
    res["declared_len"] = total
    off = 12
    js = None
    binbuf = b""
    while off + 8 <= len(data):
        clen, ctype = struct.unpack("<II", data[off:off + 8])
        body = data[off + 8:off + 8 + clen]
        if ctype == CHUNK_JSON and js is None:
            js = body
            res["json_bytes"] = clen
        elif ctype == CHUNK_BIN:
            binbuf += body
            res["bin_bytes"] += clen
        off += 8 + clen + ((4 - (clen % 4)) % 4) if False else 8 + clen
    if js is None:
        res["err"] = "no-json-chunk"
        return res
    try:
        g = json.loads(js.decode("utf-8", errors="replace"))
    except Exception as e:
        res["err"] = "json:%s" % e
        return res

    res["ok"] = True
    res["meshes"] = len(g.get("meshes", []))
    res["materials"] = len(g.get("materials", []))
    res["nodes"] = len(g.get("nodes", []))
    res["accessors"] = len(g.get("accessors", []))
    res["extensionsUsed"] = g.get("extensionsUsed", [])
    bvs = g.get("bufferViews", [])

    # mesh attribute coverage
    attrs = collections.Counter()
    for m in g.get("meshes", []):
        for p in m.get("primitives", []):
            res["prims"] += 1
            for a in (p.get("attributes") or {}):
                attrs[a] += 1
    res["surfaces_attrs"] = dict(attrs)
    res["texcoord0"] = attrs.get("TEXCOORD_0", 0)
    res["color1"] = attrs.get("COLOR_1", 0)

    # images
    for idx, im in enumerate(g.get("images", [])):
        mime = im.get("mimeType")
        entry = {"idx": idx, "name": im.get("name"), "mime": mime,
                 "bv": im.get("bufferView"), "byteLength": None,
                 "resolution": None, "uri_kind": None}
        blob = None
        if im.get("bufferView") is not None:
            bvi = im["bufferView"]
            entry["uri_kind"] = "bufferView"
            if 0 <= bvi < len(bvs):
                bv = bvs[bvi]
                entry["byteLength"] = bv.get("byteLength")
                start = bv.get("byteOffset", 0)
                blob = binbuf[start:start + (bv.get("byteLength") or 0)]
        elif im.get("uri"):
            uri = im["uri"]
            if uri.startswith("data:"):
                entry["uri_kind"] = "data-uri"
                try:
                    head, b64 = uri.split(",", 1)
                    if "base64" in head:
                        blob = base64.b64decode(b64)
                    else:
                        from urllib.parse import unquote_to_bytes
                        blob = unquote_to_bytes(b64)
                    entry["byteLength"] = len(blob)
                    if not mime and ":" in head:
                        entry["mime"] = head[5:].split(";")[0]
                except Exception as e:
                    entry["uri_kind"] = "data-uri-error:%s" % e
            else:
                entry["uri_kind"] = "external"
                entry["uri"] = uri
        if blob:
            sz = image_size(blob[:4096] if len(blob) > 4096 else blob, entry.get("mime"))
            if sz is None and len(blob) > 4096:
                sz = image_size(blob, entry.get("mime"))
            if sz:
                entry["resolution"] = [sz[0], sz[1]]
                entry["megapixels"] = round(sz[0] * sz[1] / 1e6, 3)
        res["images"].append(entry)
    return res


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=PROJECT)
    ap.add_argument("--out", default=r"D:\deepseek\_p1\art\static_audit.json")
    ap.add_argument("--json-only", action="store_true")
    a = ap.parse_args()

    root = a.root
    imports = []
    for dirpath, dirnames, filenames in os.walk(root):
        # skip the imported cache and any vcs-ish dirs
        if os.sep + ".godot" in dirpath:
            continue
        for fn in filenames:
            if fn.endswith(".import"):
                imports.append(os.path.join(dirpath, fn))
    imports.sort()

    cat_of = {}
    for p in imports:
        rel = os.path.relpath(p, root)
        parts = rel.split(os.sep)
        if len(parts) >= 3 and parts[0] == "assets" and parts[1] == "models":
            cat = parts[2]
        elif parts[0] == "tools":
            cat = "_tools_screenshots"
        else:
            cat = parts[0]
        cat_of[p] = cat

    imp_report = {}
    key_universe = collections.defaultdict(collections.Counter)
    for p in imports:
        d = parse_import(p)
        rel = os.path.relpath(p, root).replace("\\", "/")
        imp_report[rel] = {
            "importer": d["importer"], "type": d["type"],
            "params": d["params"],
            "has_subresources": d["subresources_raw"] not in (None, "{}"),
            "subresources_raw": d["subresources_raw"],
            "category": cat_of[p],
        }
        for k, v in d["params"].items():
            key_universe[(d["importer"], k)][v] += 1

    # glb parse
    glbs = []
    for dirpath, dirnames, filenames in os.walk(root):
        if os.sep + ".godot" in dirpath:
            continue
        for fn in filenames:
            if fn.lower().endswith(".glb"):
                glbs.append(os.path.join(dirpath, fn))
    glbs.sort()
    glb_report = {}
    for p in glbs:
        rel = os.path.relpath(p, root).replace("\\", "/")
        d = parse_glb(p)
        parts = rel.split("/")
        d["category"] = parts[2] if len(parts) >= 3 and parts[0] == "assets" else parts[0]
        glb_report[rel] = d

    # aggregate
    cat = collections.defaultdict(lambda: {
        "glb_count": 0, "glb_bytes": 0, "image_count": 0, "image_bytes": 0,
        "res_hist": collections.Counter(), "mime_hist": collections.Counter(),
        "texcoord0": 0, "color1": 0, "no_uv": 0, "no_img": 0, "bin_bytes": 0,
        "json_bytes": 0})
    for rel, d in glb_report.items():
        c = cat[d["category"]]
        c["glb_count"] += 1
        c["glb_bytes"] += d["bytes"]
        c["bin_bytes"] += d.get("bin_bytes") or 0
        c["json_bytes"] += d.get("json_bytes") or 0
        if d["texcoord0"]:
            c["texcoord0"] += 1
        else:
            c["no_uv"] += 1
        if d["color1"]:
            c["color1"] += 1
        if not d["images"]:
            c["no_img"] += 1
        for im in d["images"]:
            c["image_count"] += 1
            c["image_bytes"] += im.get("byteLength") or 0
            c["mime_hist"][im.get("mime")] += 1
            r = im.get("resolution")
            c["res_hist"]["%dx%d" % (r[0], r[1]) if r else "unknown"] += 1

    result = {
        "root": root,
        "import_count": len(imports),
        "glb_count": len(glbs),
        "import_report": imp_report,
        "glb_report": glb_report,
        "category_agg": {k: {kk: (dict(vv) if isinstance(vv, collections.Counter) else vv)
                             for kk, vv in v.items()} for k, v in cat.items()},
        "key_universe": {"%s :: %s" % k: dict(v) for k, v in
                         sorted(key_universe.items(), key=lambda x: str(x[0]))},
    }
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with open(a.out, "w", encoding="utf-8") as fh:
        json.dump(result, fh, ensure_ascii=False, indent=1, sort_keys=True)
    print("wrote", a.out, "imports=%d glbs=%d" % (len(imports), len(glbs)))

    if a.json_only:
        return
    print("\n=== per-category ===")
    hdr = "%-12s %5s %12s %12s %7s %12s %8s %8s" % (
        "category", "glb", "glbMB", "texMB", "images", "binMB", "noUV", "COLOR_1")
    print(hdr)
    for k in sorted(cat):
        c = cat[k]
        print("%-12s %5d %12.1f %12.2f %7d %12.1f %8d %8d" % (
            k, c["glb_count"], c["glb_bytes"] / 1e6, c["image_bytes"] / 1e6,
            c["image_count"], c["bin_bytes"] / 1e6, c["no_uv"], c["color1"]))
    print("\n=== key universe (importer :: key -> value:count) ===")
    for key in sorted(result["key_universe"]):
        print("%-60s %s" % (key, result["key_universe"][key]))


if __name__ == "__main__":
    main()
