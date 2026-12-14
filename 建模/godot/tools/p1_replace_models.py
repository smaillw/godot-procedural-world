#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Replace shipped asset models with new offline-generated GLBs, safely.

Never launches Godot. The caller runs `--import` (and check_scenes / --selftest)
separately so the "no other engine instance" guard stays in the shell.

Pipeline per asset (all steps are logged):
  1. verify   -- run tools/verify_glb.py on the NEW file; refuse on non-zero exit
  2. gate     -- GLB material baseColorFactor must be [1,1,1,1] (vertex-colour
                 pipeline multiplies base colour x vertex colour); optional
  3. backup   -- copy old <name>.glb and <name>.glb.import into the backup dir
                 (never overwritten; a second run reuses the first backup)
  4. replace  -- overwrite <name>.glb with the new file
  5. reimport -- delete .godot/imported/<base>-<md5>.md5 so Godot reimports

Usage
  python tools/p1_replace_models.py --map replace_map.json            # dry run
  python tools/p1_replace_models.py --map replace_map.json --apply
  python tools/p1_replace_models.py --auto --src-dir ... --species oak,cherry
  python tools/p1_replace_models.py --restore --backup-dir .../bk

  --map   JSON: {"<absolute new glb path>": "assets/models/trees/oak.glb", ...}
  --auto  map <src-dir>/<species>.glb -> assets/models/trees/<species>.glb
  --sync  instead of the default .md5 delete, keep import markers untouched

Exit codes: 0 ok/dry-run-ok, 1 any asset failed, 2 bad arguments.

Ownership: only assets/models/<category>/<name>.glb (+ .glb.import, imported
artifacts, backups) may be written. Everything else is refused.
"""
import argparse
import glob
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys

ROOT = r"D:\游戏\建模\godot"
IMPORTED = os.path.join(ROOT, ".godot", "imported")
VERIFY = os.path.join(ROOT, "tools", "verify_glb.py")
DEFAULT_BACKUP = os.path.join(r"D:\游戏\建模", "_backup_model_replace")  # 备份放在工程外：不占工程体积、不会被 --import/导出打进包体

ASSET_RE = r"assets[\\/]models[\\/][^\\/]+[\\/][^\\/]+\.glb"
FORBIDDEN = ("project.godot", "scripts/", "shaders/", "scenes/", "tools/")

KINDS = {
    "oak": "trees", "cherry": "trees", "willow": "trees", "pine": "trees",
    "palm": "trees", "birch": "trees", "verdant": "trees", "ember": "trees",
    "glowmoon": "trees", "amethyst": "trees", "blossom": "trees",
}


def die(msg, code=1):
    print("[REFUSE] " + msg)
    return code


def res_uri(rel):
    return "res://" + rel.replace("\\", "/")


def imported_paths(rel):
    """(scn, md5) files in .godot/imported for this res:// path."""
    base = os.path.basename(rel)
    h = hashlib.md5(res_uri(rel).encode()).hexdigest()
    stem = os.path.join(IMPORTED, "%s-%s" % (base, h))
    return stem + ".scn", stem + ".scn.md5"


def read_glb_json(path):
    """Return the decoded JSON chunk of a .glb, or None."""
    with open(path, "rb") as f:
        data = f.read()
    if len(data) < 20:
        return None
    magic, version, length = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF":
        return None
    off = 12
    while off + 8 <= len(data):
        clen, ctype = struct.unpack_from("<II", data, off)
        off += 8
        chunk = data[off:off + clen]
        off += clen
        if ctype == 0x4E4F534A:  # JSON
            return json.loads(chunk.decode("utf-8"))
    return None


def material_gate(path):
    """Vertex-colour pipeline gate.

    Body/foliage materials feed vertex colour x albedo, so their baseColorFactor
    must be white (or absent).  The inverted-hull Outline material is the one
    exception: the shipped convention is a near-black base colour (~0.0066) that
    tints the shell, and vertex_color_use_as_albedo=true keeps it dark.
    No material may reference a texture.
    """
    gltf = read_glb_json(path)
    if gltf is None:
        return False, "cannot decode GLB JSON chunk"
    mats = gltf.get("materials", [])
    bad = []
    n_outline = 0
    for i, m in enumerate(mats):
        name = (m.get("name") or "").lower()
        pbr = m.get("pbrMetallicRoughness", {}) or {}
        for key in ("baseColorTexture", "metallicRoughnessTexture"):
            if key in pbr:
                bad.append("material[%d].%s present" % (i, key))
        if "baseColorFactor" in pbr:
            f = list(pbr["baseColorFactor"]) + [1.0] * (4 - len(pbr["baseColorFactor"]))
            if "outline" in name:
                n_outline += 1
                if any(c > 0.05 for c in f[:3]):
                    bad.append("outline material[%d] base too bright: %s" % (i, pbr["baseColorFactor"]))
            elif any(abs(c - 1.0) > 1e-3 for c in f):
                bad.append("material[%d](%s).baseColorFactor=%s" % (i, m.get("name"), pbr["baseColorFactor"]))
    n_tex = len(gltf.get("textures", []) or [])
    if n_tex:
        bad.append("%d texture(s) in GLB" % n_tex)
    return (not bad), ("; ".join(bad) if bad else
                       "%d material(s), %d outline exempt, no textures" % (len(mats), n_outline))


def cmd_verify(path):
    if not os.path.isfile(VERIFY):
        return 2, "verify_glb.py missing"
    p = subprocess.run([sys.executable, VERIFY, path], capture_output=True, text=True,
                       encoding="utf-8", errors="replace")
    out = (p.stdout or "") + (p.stderr or "")
    return p.returncode, out.strip().splitlines()[-1] if out.strip() else "(no output)"


def rel_of_asset(rel):
    rel = rel.replace("\\", "/")
    norm = os.path.normpath(rel).replace("\\", "/")
    if not norm.startswith("assets/models/"):
        return None
    if not norm.endswith(".glb"):
        return None
    parts = norm.split("/")
    if len(parts) != 4:
        return None
    return norm


def unsafe(rel):
    low = rel.replace("\\", "/").lower()
    for f in FORBIDDEN:
        if f in low:
            return True
    return False


def do_restore(backup_dir, assets):
    ok = 0
    for rel in assets:
        src = os.path.join(backup_dir, rel.replace("/", os.sep))
        dst = os.path.join(ROOT, rel.replace("/", os.sep))
        if not os.path.isfile(src):
            print("[restore] MISSING backup: " + src)
            continue
        shutil.copy2(src, dst)
        scn, md5 = imported_paths(rel)
        for marker in (md5,):
            if os.path.isfile(marker):
                os.remove(marker)
                print("[restore] reimport marker removed: " + os.path.basename(marker))
        print("[restore] %s <- %s" % (rel, src))
        ok += 1
    print("\nrestored %d/%d assets; now run: --import, then tools/check_scenes.gd" % (ok, len(assets)))
    return 0 if ok == len(assets) else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--map", help="JSON map: {new_glb_abs_path: asset_rel_path}")
    ap.add_argument("--auto", action="store_true", help="map <src-dir>/<species>.glb by filename")
    ap.add_argument("--src-dir", default=r"D:\游戏\建模\_pilot_oak\_rollout")
    ap.add_argument("--species", default="", help="comma list for --auto (default: all *.glb in src-dir)")
    ap.add_argument("--apply", action="store_true", help="actually write (default: dry run)")
    ap.add_argument("--restore", action="store_true", help="restore from --backup-dir")
    ap.add_argument("--backup-dir", default=DEFAULT_BACKUP)
    ap.add_argument("--skip-verify", action="store_true")
    ap.add_argument("--allow-nonwhite", action="store_true")
    args = ap.parse_args()

    mapping = {}
    if args.restore:
        if not os.path.isdir(args.backup_dir):
            return die("backup dir not found: " + args.backup_dir, 2)
        assets = sorted(os.path.relpath(p, args.backup_dir).replace("\\", "/")
                        for p in glob.glob(os.path.join(args.backup_dir, "assets", "**", "*.glb"), recursive=True))
        if not assets:
            return die("no .glb found under backup dir", 2)
        print("restore plan: %d asset(s) from %s" % (len(assets), args.backup_dir))
        return 0 if not args.apply else do_restore(args.backup_dir, assets)

    if args.map:
        with open(args.map, "r", encoding="utf-8") as f:
            raw = json.load(f)
        for k, v in raw.items():
            mapping[os.path.abspath(k)] = v
    elif args.auto:
        if args.species:
            names = [s.strip() for s in args.species.split(",") if s.strip()]
        else:
            names = [os.path.splitext(os.path.basename(p))[0]
                     for p in sorted(glob.glob(os.path.join(args.src_dir, "*.glb")))]
        for n in names:
            mapping[os.path.join(args.src_dir, n + ".glb")] = "assets/models/%s/%s.glb" % (KINDS.get(n, "trees"), n)
    else:
        return die("need --map or --auto (or --restore)", 2)

    rows = []
    failed = 0
    for new_abs, rel in mapping.items():
        rel = rel_of_asset(rel)
        if rel is None or unsafe(rel):
            failed += 1
            rows.append((rel or repr(rel), "REFUSED path", ""))
            continue
        if not os.path.isfile(new_abs):
            failed += 1
            rows.append((rel, "MISSING new file", new_abs))
            continue
        new_bytes = os.path.getsize(new_abs)
        new_sha = hashlib.sha256(open(new_abs, "rb").read()).hexdigest()[:16]

        vmsg = ""
        if not args.skip_verify:
            rc, vmsg = cmd_verify(new_abs)
            if rc != 0:
                failed += 1
                rows.append((rel, "VERIFY FAILED", vmsg))
                continue

        gok, gmsg = material_gate(new_abs)
        if not gok and not args.allow_nonwhite:
            failed += 1
            rows.append((rel, "MATERIAL GATE FAILED", gmsg))
            continue

        dst = os.path.join(ROOT, rel.replace("/", os.sep))
        old_bytes = os.path.getsize(dst) if os.path.isfile(dst) else -1
        scn, md5 = imported_paths(rel)
        scn_bytes = os.path.getsize(scn) if os.path.isfile(scn) else -1

        if args.apply:
            bk = os.path.join(args.backup_dir, rel.replace("/", os.sep))
            os.makedirs(os.path.dirname(bk), exist_ok=True)
            for src, suffix in ((dst, ""), (dst + ".import", ".import"),
                                (scn, ".scn")):
                if os.path.isfile(src):
                    tgt = bk + suffix
                    if not os.path.isfile(tgt):
                        shutil.copy2(src, tgt)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(new_abs, dst)
            for marker in (md5,):
                if os.path.isfile(marker):
                    os.remove(marker)
            print("[replace] %s  %d B -> %d B  sha=%s" % (rel, old_bytes, new_bytes, new_sha))
        rows.append((rel, "OK%s" % ("" if args.apply else " (dry)"),
                     "old %d -> new %d B | %s | scn %d B | %s" % (old_bytes, new_bytes, new_sha,
                                                                  scn_bytes,
                                                                  "verify:" + vmsg if vmsg else gmsg)))

    print("\n%-42s %-22s %s" % ("asset", "status", "detail"))
    print("-" * 120)
    for r in rows:
        print("%-42s %-22s %s" % r)

    print("\n%d asset(s): %d ok, %d failed%s" % (len(rows), len(rows) - failed, failed,
                                                 "" if args.apply else "  [DRY RUN]"))
    if args.apply and failed == 0:
        print("next:  godot --headless --path \"%s\" --import   (expect the replaced assets reimported)" % ROOT)
        print("then:  tools/check_scenes.gd  ->  --selftest  ->  perf probe")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
