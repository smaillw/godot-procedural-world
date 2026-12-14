#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""P1 quarantine tool: MOVE unreferenced import artefacts out of the project tree.

NEVER deletes anything. Every moved file lands in D:\\deepseek\\_p1\\art\\quarantine\\
with its original basename, so rollback == move the files back.

Modes:
  measure                  print assets/ .godot/imported tools/ project totals
  png     [--apply]        quarantine the 70 unreferenced tools/*.png (+.import +.ctex +.md5)
  orphan  [--apply]        quarantine the stale .scn/.md5 in .godot/imported with no live source

Dry-run by default. Godot is never invoked.
"""
import argparse, csv, hashlib, json, os, re, shutil, sys

PROJ = r"D:\游戏\建模\godot"
QUAR = r"D:\deepseek\_p1\art\quarantine"
IMPORTED = os.path.join(PROJ, ".godot", "imported")
TOOLS = os.path.join(PROJ, "tools")
ASSETS = os.path.join(PROJ, "assets")


def res_to_path(res_path: str) -> str:
    return os.path.join(PROJ, res_path.replace("res://", "").replace("/", os.sep))


def pathhash(res_path: str) -> str:
    """Godot's import hash is md5 of the res:// path string."""
    return hashlib.md5(res_path.encode("utf-8")).hexdigest()


def parse_import(imp_path: str) -> dict:
    txt = open(imp_path, encoding="utf-8").read()
    out = {}
    m = re.search(r'^source_file="(.+?)"', txt, re.M)
    if m:
        out["source_file"] = m.group(1)
    m = re.search(r'^dest_files=\[(.+?)\]', txt, re.M)
    if m:
        out["dest_files"] = [s.strip().strip('"') for s in m.group(1).split(",")]
    m = re.search(r'^path="(.+?)"', txt, re.M)
    if m:
        out["path"] = m.group(1)
    return out


def dir_stat(p: str):
    if not os.path.isdir(p):
        return {"files": 0, "bytes": 0, "missing": True}
    n = b = 0
    for root, _d, fs in os.walk(p):
        for f in fs:
            n += 1
            try:
                b += os.path.getsize(os.path.join(root, f))
            except OSError:
                pass
    return {"files": n, "bytes": b, "missing": False}


def measure(tag):
    a = dir_stat(ASSETS)
    g = dir_stat(IMPORTED)
    t = dir_stat(TOOLS)
    p = dir_stat(PROJ)
    print(f"--- {tag} ---")
    for label, d in (("assets/", a), (".godot/imported", g),
                     ("tools/", t), ("PROJECT total", p)):
        print("  %-18s files=%-6d bytes=%-14d MiB=%8.2f" % (
            label, d["files"], d["bytes"], d["bytes"] / (1 << 20)))
    return {"assets": a, "imported": g, "tools": t, "project": p}


def expected_dest_files():
    """Every dest_file declared by a live .import under the project."""
    live = set()
    for root, _d, fs in os.walk(PROJ):
        if os.sep + ".godot" + os.sep in root + os.sep:
            continue
        for f in fs:
            if f.endswith(".import"):
                full = os.path.join(root, f)
                for d in parse_import(full).get("dest_files", []):
                    live.add(os.path.basename(res_to_path(d)))
    return live


def do_moves(plan, manifest, apply_):
    """plan: list of (kind, src_abs, quar_subdir, dst_basename)"""
    rows = []
    for kind, src, sub, dstname in plan:
        dst = os.path.join(QUAR, sub, dstname)
        size = os.path.getsize(src)
        rows.append({"kind": kind, "original_path": src, "quarantine_path": dst,
                     "bytes": size})
        if apply_:
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            if os.path.exists(dst):
                print("  !! REFUSE: quarantine destination already exists:", dst)
                sys.exit(3)
            shutil.move(src, dst)
        else:
            print("  [dry-run] %-12s %s -> %s" % (kind, src, dst))
    if apply_ and rows:
        new = not os.path.exists(manifest)
        with open(manifest, "a", newline="", encoding="utf-8") as fh:
            w = csv.DictWriter(fh, fieldnames=["kind", "original_path",
                                               "quarantine_path", "bytes"])
            if new:
                w.writeheader()
            w.writerows(rows)
        print("  manifest appended:", manifest)
    return rows


def mode_png(apply_):
    pngs = sorted(f for f in os.listdir(TOOLS)
                  if f.lower().endswith(".png"))
    print("tools/*.png found:", len(pngs))
    plan = []
    total = 0
    for name in pngs:
        png = os.path.join(TOOLS, name)
        imp = png + ".import"
        if not os.path.exists(imp):
            print("  !! no .import for", name, "- leaving in place")
            continue
        info = parse_import(imp)
        res_src = info.get("source_file", "res://tools/" + name)
        if res_src != "res://tools/" + name:
            print("  !! unexpected source_file", res_src, "- SKIP")
            continue
        dests = info.get("dest_files", [])
        if len(dests) != 1:
            print("  !! unexpected dest_files", dests, "- SKIP")
            continue
        want = pathhash(res_src)
        base = os.path.basename(res_to_path(dests[0]))
        if want not in base:
            print("  !! hash mismatch for", name, base, "- SKIP")
            continue
        ctex = res_to_path(dests[0])
        md5 = ctex[:-len(".ctex")] + ".md5"
        for p in (ctex, md5):
            if not os.path.exists(p):
                print("  !! missing imported artefact", p, "- SKIP")
                continue
        total += os.path.getsize(png)
        plan.append(("png", png, "png", name))
        plan.append(("png.import", imp, "png_import", name + ".import"))
        plan.append(("ctex", ctex, "ctex", base))
        plan.append(("ctex.md5", md5, "ctex_md5", os.path.basename(md5)))
    print("plan entries:", len(plan), " png bytes:", total)
    return do_moves(plan, os.path.join(QUAR, "manifest.csv"), apply_)


def mode_orphan(apply_):
    live = expected_dest_files()
    print("live dest_files declared by scene imports:", len(live))
    plan = []
    total = 0
    for f in sorted(os.listdir(IMPORTED)):
        if f.endswith(".md5") or f in live:
            continue
        full = os.path.join(IMPORTED, f)
        # recover the claimed source: <stem>.<ext>-<hash>.<outext>
        m = re.match(r"^(?P<stem>.+?)-(?P<h>[0-9a-f]{32})\.(?P<ext>[^.]+)$", f)
        claimed = m.group("stem") if m else "?"
        # does ANY real file with that basename exist whose pathhash matches?
        real = False
        for root, _d, fs in os.walk(ASSETS):
            if claimed in fs:
                rel = "res://" + os.path.relpath(os.path.join(root, claimed),
                                                 PROJ).replace(os.sep, "/")
                if m and pathhash(rel) == m.group("h"):
                    real = True
                    break
        if real:
            print("  skip (live):", f)
            continue
        md5 = full[:-len("." + f.rsplit(".", 1)[1])] + ".md5"
        total += os.path.getsize(full)
        plan.append(("orphan_scn", full, "orphan_scn", f))
        if os.path.exists(md5):
            plan.append(("orphan_md5", md5, "orphan_scn_md5", os.path.basename(md5)))
    print("orphans:", sum(1 for p in plan if p[0] == "orphan_scn"),
          " bytes:", total)
    return do_moves(plan, os.path.join(QUAR, "manifest.csv"), apply_)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["measure", "png", "orphan"])
    ap.add_argument("--apply", action="store_true")
    a = ap.parse_args()
    meas = measure("BEFORE " + a.mode + (" (APPLY)" if a.apply else " (dry-run)"))
    if a.mode == "measure":
        return
    rows = mode_png(a.apply) if a.mode == "png" else mode_orphan(a.apply)
    moved = sum(r["bytes"] for r in rows) if a.apply else 0
    measure("AFTER " + a.mode + (" (APPLY)" if a.apply else " (dry-run)"))
    if a.apply:
        print("moved %d entries, %d bytes (%.2f MiB)" % (
            len(rows), moved, moved / (1 << 20)))


if __name__ == "__main__":
    main()
