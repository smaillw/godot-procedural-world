#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Apply / revert import-setting overrides on .glb.import files, and measure the
resulting .godot/imported artifact size.

This script performs FILE OPERATIONS ONLY -- it never launches Godot. The caller
runs `--import` separately so the "no other Godot instance" guard stays in the
shell where it can be checked right before the launch.

Ownership rules honoured:
  * only files under assets/models/*/  *.glb.import may be written
  * the first write to any .import copies it to <name>.bak-p1 (never overwritten)
  * a hard refuse-list blocks every path the task forbids

Usage:
  python tools/p1_apply_import.py --asset assets/models/trees/pine.glb \
      --set meshes/light_baking=0 --set meshes/ensure_tangents=false
  python tools/p1_apply_import.py --asset 'assets/models/carpet/*.glb' --set meshes/light_baking=0
  python tools/p1_apply_import.py --asset 'assets/models/carpet/*.glb' --restore
  python tools/p1_apply_import.py --asset assets/models/trees/pine.glb --show

--asset accepts a single relative path OR a glob (quote it so the shell does not
expand it first). Every expanded file is validated independently; a refused file
is reported and skipped instead of aborting the whole batch. Exit code is 1 if
any file failed.
"""
import argparse, glob, hashlib, os, re, shutil, sys, json

ROOT = r"D:\游戏\建模\godot"
IMPORTED = os.path.join(ROOT, ".godot", "imported")

# paths this task owns -- anything else is refused outright.
# NOTE: this validates the .glb source path (the caller passes ".../<name>.glb");
# the derived .glb.import path is checked separately in process_one().
ALLOWED_GLB_RE = re.compile(r"^assets[\\/]models[\\/][^\\/]+[\\/][^\\/]+\.glb$", re.I)
ALLOWED_IMPORT_RE = re.compile(r"^assets[\\/]models[\\/][^\\/]+[\\/][^\\/]+\.glb\.import$", re.I)

# never touch these even by accident
FORBIDDEN = [
    "scripts/world_gen.gd", "project.godot", "shaders",
    "tools/check_scenes.gd", "tools/verify_glb.py", "tools/export_all.py",
]


def scn_path_for(glb_rel):
    """Imported artifact path = .godot/imported/<base>-md5(res://path).scn"""
    res = "res://" + glb_rel.replace("\\", "/")
    h = hashlib.md5(res.encode()).hexdigest()
    base = os.path.basename(glb_rel)
    return os.path.join(IMPORTED, "%s-%s.scn" % (base, h)), res


def import_path_for(glb_rel):
    return os.path.join(ROOT, glb_rel.replace("/", os.sep)) + ".import"


def load_params(text):
    """Return (lines, {key: (line_index, value)}) for the [params] section."""
    lines = text.split("\n")
    params = {}
    section = None
    for i, ln in enumerate(lines):
        s = ln.strip()
        if s.startswith("[") and s.endswith("]"):
            section = s[1:-1]
            continue
        if section == "params" and "=" in ln and not ln.startswith(" ") and not ln.startswith("\t"):
            k = ln.split("=", 1)[0].strip()
            params[k] = (i, ln.split("=", 1)[1].strip())
    return lines, params


def expand_assets(raw):
    """Expand --asset (single path or glob, relative to ROOT) into glb rel paths."""
    raw = raw.replace("\\", "/")
    if any(ch in raw for ch in "*?["):
        matches = sorted(glob.glob(os.path.join(ROOT, raw.replace("/", os.sep))))
        if not matches:
            sys.exit("REFUSED: no asset matches %r" % raw)
    else:
        matches = [os.path.join(ROOT, raw.replace("/", os.sep))]
    return [os.path.relpath(m, ROOT).replace("\\", "/") for m in matches]


def process_one(a, glb_rel):
    """Process one asset. Returns (ok, result_dict). Never raises SystemExit."""
    ipath = import_path_for(glb_rel)
    if not ALLOWED_GLB_RE.match(glb_rel.replace("/", os.sep)):
        return False, {"asset": glb_rel, "error": "outside assets/models/*/*.glb"}
    if not ALLOWED_IMPORT_RE.match((glb_rel + ".import").replace("/", os.sep)):
        return False, {"asset": glb_rel, "error": "derived .import path is not assets/models/*/*.glb.import"}
    for bad in FORBIDDEN:
        if bad.lower() in glb_rel.lower():
            return False, {"asset": glb_rel, "error": "matches forbidden path %s" % bad}
    if not os.path.isfile(ipath):
        return False, {"asset": glb_rel, "error": "no such .import: %s" % ipath}

    bak = ipath + ".bak-p1"
    scn, res = scn_path_for(glb_rel)
    scn_before = os.path.getsize(scn) if os.path.exists(scn) else None

    if a.restore:
        if not os.path.isfile(bak):
            return False, {"asset": glb_rel, "error": "no backup at %s" % bak}
        shutil.copy2(bak, ipath)
        return True, {"asset": glb_rel, "action": "restore", "from": bak,
                      "scn": scn, "scn_bytes_before": scn_before}

    with open(ipath, "r", encoding="utf-8") as fh:
        text = fh.read()
    lines, params = load_params(text)

    if a.show:
        return True, {"asset": glb_rel, "import": ipath,
                      "params": {k: v[1] for k, v in params.items()},
                      "scn": scn, "scn_bytes": scn_before}

    if not a.set:
        return False, {"asset": glb_rel, "error": "nothing to do: pass --set, --restore or --show"}

    # plan the whole change first, so a bad key never leaves a half-written file
    planned = {}
    for kv in a.set:
        if "=" not in kv:
            return False, {"asset": glb_rel, "error": "bad --set (need KEY=VALUE): %s" % kv}
        k, v = kv.split("=", 1)
        k, v = k.strip(), v.strip()
        if k not in params:
            return False, {"asset": glb_rel,
                           "error": "key %r does not exist in %s (won't invent keys)" % (k, ipath)}
        idx, old = params[k]
        planned[k] = (idx, old, v)

    # make the one-time backup before the FIRST mutation ever
    backup_created = False
    if not os.path.isfile(bak):
        shutil.copy2(ipath, bak)
        backup_created = True

    applied = {}
    for k, (idx, old, v) in planned.items():
        if old == v:
            applied[k] = {"from": old, "to": v, "line": idx + 1, "noop": True}
            continue
        lines[idx] = "%s=%s" % (k, v)
        applied[k] = {"from": old, "to": v, "line": idx + 1}

    with open(ipath, "w", encoding="utf-8", newline="") as fh:
        fh.write("\n".join(lines))
    return True, {"asset": glb_rel, "action": "apply", "import": ipath, "backup": bak,
                  "backup_created": backup_created, "applied": applied,
                  "scn": scn, "scn_bytes_before": scn_before}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--asset", required=True,
                    help="path relative to project root, or a quoted glob, e.g. 'assets/models/carpet/*.glb'")
    ap.add_argument("--set", action="append", default=[], help="KEY=VALUE override, repeatable")
    ap.add_argument("--restore", action="store_true")
    ap.add_argument("--show", action="store_true")
    ap.add_argument("--quiet", action="store_true", help="only print the final summary")
    a = ap.parse_args()

    if len([x for x in (a.restore, a.show) if x]) > 1:
        sys.exit("REFUSED: --restore and --show are mutually exclusive")

    glbs = expand_assets(a.asset)
    results, failures = [], 0
    for glb_rel in glbs:
        ok, res = process_one(a, glb_rel)
        results.append(res)
        if not ok:
            failures += 1
            if not a.quiet:
                print(json.dumps(res, ensure_ascii=False))
        elif not a.quiet:
            print(json.dumps(res, ensure_ascii=False, indent=1))

    # summary
    changed = [r for r in results if r.get("action") == "apply"]
    touched = [k for r in changed for k, v in (r.get("applied") or {}).items()
               if not v.get("noop")]
    print(json.dumps({
        "asset_glob": a.asset,
        "matched": len(glbs),
        "failed": failures,
        "applied_files": len(changed),
        "keys_touched": sorted(set(touched)),
        "restored_files": len([r for r in results if r.get("action") == "restore"]),
    }, ensure_ascii=False, indent=1))
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
