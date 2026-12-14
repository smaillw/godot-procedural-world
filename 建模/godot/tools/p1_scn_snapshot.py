#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Print a JSON snapshot of one asset category's imported artifacts: for every
assets/models/<cat>/*.glb, resolve the .import dest_files entry and report the
.scn byte size + mtime + the .import byte size.

Read-only. Used by tools/p1_t1_carpet.ps1 for the before/after A/B evidence chain.

Usage: python tools/p1_scn_snapshot.py --category carpet
"""
import argparse, json, os, re, sys

ROOT = r"D:\游戏\建模\godot"
IMPORTED = os.path.join(ROOT, ".godot", "imported")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--category", required=True)
    ap.add_argument("--root", default=ROOT)
    a = ap.parse_args()

    root = a.root
    imported = os.path.join(root, ".godot", "imported")
    d = os.path.join(root, "assets", "models", a.category)
    if not os.path.isdir(d):
        sys.exit("no such category dir: %s" % d)

    out = {}
    for fn in sorted(os.listdir(d)):
        if not fn.endswith(".glb"):
            continue
        ip = os.path.join(d, fn + ".import")
        rec = {"import": ip, "import_exists": os.path.isfile(ip)}
        if rec["import_exists"]:
            rec["import_bytes"] = os.path.getsize(ip)
            text = open(ip, encoding="utf-8").read()
            m = re.search(r"^dest_files=\[(.+?)\]", text, re.M)
            name = os.path.basename(m.group(1).strip().strip('"').strip()) if m else ""
            rec["dest_files_raw"] = m.group(1).strip() if m else None
            rec["scn"] = name
            p = os.path.join(imported, name)
            rec["scn_exists"] = os.path.isfile(p)
            rec["bytes"] = os.path.getsize(p) if rec["scn_exists"] else -1
            rec["mtime"] = os.path.getmtime(p) if rec["scn_exists"] else 0
        out[fn] = rec

    print(json.dumps(out, ensure_ascii=False))


if __name__ == "__main__":
    main()
