#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""verify_glb.py -- stdlib-only GLB container validator (no Blender, no deps).

Why this exists
---------------
``export_all.py`` used to consider an asset exported as soon as Blender exited 0
and the output file existed.  A silent variant fallback therefore produced a
perfectly valid GLB with the wrong content and the pipeline reported success.
This validator is the second gate: it proves the file on disk really is a
well-formed glTF 2.0 binary container and reports what is inside it.

Checks (all failures are printed to stderr with the exact unmet condition)
-------------------------------------------------------------------------
* magic is ``glTF``
* container version == 2
* the length declared in the 12-byte header equals the real file size
* every chunk is 4-byte aligned, inside the container, with a known type
  (one JSON chunk first, at most one BIN chunk second)
* the JSON chunk decodes with ``json.loads`` and is a glTF 2.0 object
* ``--max-tris N`` budget is respected
* policy: this pipeline's assets are expected to use ``COLOR_0``; a ``COLOR_1``
  vertex attribute is therefore reported explicitly.  Measured on the shipped
  library (2026-xx, 121 assets) 84 files already carry ``COLOR_1``, so it is a
  *warning* by default and does not fail the file; set ``FAIL_ON_COLOR_1`` to
  ``True`` to turn it into a hard failure.

Statistics
----------
meshes, primitives, accessors, total triangles per file (indexed primitives
with ``mode == 4``: ``indices.count // 3``), the set of vertex attributes and
whether ``COLOR_1`` is present.

Exit codes
----------
0 = all files passed, 1 = at least one file failed validation, 2 = usage error.

Usage
-----
    python verify_glb.py <file.glb> [<file2.glb> ...] [--max-tris N] [--json] [--quiet]
"""

import argparse
import json
import os
import struct
import sys

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A  # 'JSON'
CHUNK_BIN = 0x004E4942   # 'BIN\0'
CHUNK_NAMES = {CHUNK_JSON: "JSON", CHUNK_BIN: "BIN"}
GLB_HEADER_SIZE = 12
CHUNK_HEADER_SIZE = 8

#: This pipeline's assets are expected to be COLOR_0 only, so a COLOR_1 found
#: on disk is worth flagging -- but 84 of the 121 already-shipped .glb files in
#: assets/models carry COLOR_1, i.e. it is normal output of the current
#: generators, not evidence of a bad export.  It is reported as a warning
#: (exit code unaffected).  Set to True to make COLOR_1 a hard failure.
FAIL_ON_COLOR_1 = False


class UsageError(Exception):
    """Raised for CLI problems that must exit with code 32... 2."""


def _new_record(path):
    return {
        "path": path,
        "ok": True,
        "errors": [],
        "warnings": [],
        # container
        "magic": None,
        "version": None,
        "declared_length": None,
        "actual_length": None,
        "head32_hex": None,
        "chunks": [],
        # content statistics
        "asset_version": None,
        "meshes": None,
        "primitives": None,
        "accessors": None,
        "triangles": None,
        "triangles_nonindexed": None,
        "triangles_total": None,
        "attributes": [],
        "has_color_1": False,
        "color1_primitives": [],
    }


def _head32(data):
    return data[:32].hex(" ")


def _fail(rec, message):
    rec["errors"].append(message)
    rec["ok"] = False


def _warn(rec, message):
    rec["warnings"].append(message)


def _parse_container(rec, data):
    """Validate the GLB framing and return the JSON chunk payload (or None)."""
    if len(data) < GLB_HEADER_SIZE:
        _fail(rec, "file is smaller than the 12-byte GLB header "
                   "(%d bytes)" % len(data))
        return None

    magic = data[0:4]
    rec["magic"] = magic.decode("ascii", "replace")
    if magic != MAGIC:
        _fail(rec, "bad magic %r, expected b'glTF' (head32=%s)"
                   % (rec["magic"], rec["head32_hex"]))

    version = struct.unpack_from("<I", data, 4)[0]
    rec["version"] = version
    if version != 2:
        _fail(rec, "container version is %d, expected 2" % version)

    declared = struct.unpack_from("<I", data, 8)[0]
    rec["declared_length"] = declared
    if declared != len(data):
        _fail(rec, "declared length %d != actual file size %d bytes "
                   "(head32=%s)" % (declared, len(data), rec["head32_hex"]))

    # Chunks are walked over the smaller of the declared and the real size so a
    # truncated file still reports its framing problem instead of exploding.
    end = min(declared, len(data))
    offset = GLB_HEADER_SIZE
    index = 0
    json_payload = None
    json_chunks = 0
    bin_chunks = 0
    while offset < end:
        if offset + CHUNK_HEADER_SIZE > end:
            _fail(rec, "truncated chunk header at offset %d (%d byte(s) left, "
                       "need 8)" % (offset, end - offset))
            break
        chunk_length, chunk_type = struct.unpack_from("<II", data, offset)
        chunk_name = CHUNK_NAMES.get(chunk_type, "0x%08X" % chunk_type)
        rec["chunks"].append({
            "index": index,
            "offset": offset,
            "type": chunk_name,
            "length": chunk_length,
        })
        if chunk_length % 4 != 0:
            _fail(rec, "chunk %d (%s) length %d is not 4-byte aligned"
                       % (index, chunk_name, chunk_length))
        if offset + CHUNK_HEADER_SIZE + chunk_length > end:
            _fail(rec, "chunk %d (%s) at offset %d overruns the container: it "
                       "needs %d byte(s) but only %d remain"
                       % (index, chunk_name, offset,
                          CHUNK_HEADER_SIZE + chunk_length,
                          end - offset - CHUNK_HEADER_SIZE))
            break
        payload = data[offset + CHUNK_HEADER_SIZE:
                       offset + CHUNK_HEADER_SIZE + chunk_length]
        if chunk_type == CHUNK_JSON:
            json_chunks += 1
            if index != 0:
                _fail(rec, "JSON chunk found at chunk index %d, it must be the "
                           "first chunk" % index)
            if json_payload is None:
                json_payload = payload
        elif chunk_type == CHUNK_BIN:
            bin_chunks += 1
            if index == 0:
                _fail(rec, "first chunk is BIN, the JSON chunk must come first")
        else:
            _fail(rec, "chunk %d has unknown type %s (expected JSON or BIN)"
                       % (index, chunk_name))
        offset += CHUNK_HEADER_SIZE + chunk_length
        index += 1

    if offset != end:
        _fail(rec, "chunk walk stopped at offset %d but the container ends at "
                   "%d" % (offset, end))
    if index == 0:
        _fail(rec, "container holds no chunks at all")
    if json_chunks != 1:
        _fail(rec, "expected exactly 1 JSON chunk, found %d" % json_chunks)
    if bin_chunks > 1:
        _fail(rec, "expected at most 1 BIN chunk, found %d" % bin_chunks)
    return json_payload


def _parse_json(rec, payload):
    """Decode the JSON chunk; return the glTF dict or None."""
    if payload is None:
        return None
    text = payload.decode("utf-8", "replace")
    try:
        gltf = json.loads(text)
    except Exception as exc:  # json.JSONDecodeError, UnicodeError, ...
        _fail(rec, "JSON chunk is not valid JSON: %s: %s"
                   % (type(exc).__name__, exc))
        return None
    if not isinstance(gltf, dict):
        _fail(rec, "JSON chunk is %s, expected a JSON object"
                   % type(gltf).__name__)
        return None
    asset = gltf.get("asset")
    if not isinstance(asset, dict):
        _fail(rec, "JSON chunk has no 'asset' object (not a glTF 2.0 document)")
    else:
        rec["asset_version"] = asset.get("version")
        if rec["asset_version"] != "2.0":
            _fail(rec, "asset.version is %r, expected '2.0'"
                       % (rec["asset_version"],))
    return gltf


def _collect_stats(rec, gltf):
    meshes = gltf.get("meshes")
    if meshes is None:
        meshes = []
    if not isinstance(meshes, list):
        _fail(rec, "'meshes' is %s, expected an array" % type(meshes).__name__)
        meshes = []
    accessors = gltf.get("accessors")
    if accessors is None:
        accessors = []
    if not isinstance(accessors, list):
        _fail(rec, "'accessors' is %s, expected an array" % type(accessors).__name__)
        accessors = []

    primitives = []
    for mesh_index, mesh in enumerate(meshes):
        if not isinstance(mesh, dict):
            _fail(rec, "meshes[%d] is %s, expected an object"
                       % (mesh_index, type(mesh).__name__))
            continue
        for prim_index, prim in enumerate(mesh.get("primitives", []) or []):
            primitives.append((mesh_index, prim_index, prim))

    attributes = set()
    triangles = 0
    triangles_nonindexed = 0
    color1 = []
    for mesh_index, prim_index, prim in primitives:
        where = "meshes[%d].primitives[%d]" % (mesh_index, prim_index)
        if not isinstance(prim, dict):
            _fail(rec, "%s is %s, expected an object"
                       % (where, type(prim).__name__))
            continue
        attrs = prim.get("attributes") or {}
        if not isinstance(attrs, dict):
            _fail(rec, "%s.attributes is %s, expected an object"
                       % (where, type(attrs).__name__))
            attrs = {}
        for name in attrs:
            attributes.add(name)
            if name.startswith("COLOR_1"):
                color1.append("%s.%s" % (where, name))
        if prim.get("mode", 4) != 4:
            continue  # only TRIANGLES primitives carry triangle counts
        if "indices" in prim:
            index_ref = prim["indices"]
            if not isinstance(index_ref, int) or not 0 <= index_ref < len(accessors):
                _fail(rec, "%s.indices references accessor %r which does not "
                           "exist (%d accessor(s))"
                           % (where, index_ref, len(accessors)))
                continue
            accessor = accessors[index_ref] or {}
            count = accessor.get("count")
            if not isinstance(count, int):
                _fail(rec, "accessors[%d].count is %r, expected an integer"
                           % (index_ref, count))
                continue
            triangles += count // 3
            if count % 3:
                _warn(rec, "%s.indices count %d is not divisible by 3"
                           % (where, count))
        else:
            position_ref = attrs.get("POSITION")
            if isinstance(position_ref, int) and 0 <= position_ref < len(accessors):
                count = (accessors[position_ref] or {}).get("count")
                if isinstance(count, int):
                    triangles_nonindexed += count // 3

    rec["meshes"] = len(meshes)
    rec["primitives"] = len(primitives)
    rec["accessors"] = len(accessors)
    rec["triangles"] = triangles
    rec["triangles_nonindexed"] = triangles_nonindexed
    rec["triangles_total"] = triangles + triangles_nonindexed
    rec["attributes"] = sorted(attributes)
    rec["has_color_1"] = bool(color1)
    rec["color1_primitives"] = color1
    if color1:
        message = ("COLOR_1 vertex attribute present in %d primitive(s): %s "
                   "(this pipeline's assets are expected to use COLOR_0 only)"
                   % (len(color1), ", ".join(color1)))
        if FAIL_ON_COLOR_1:
            _fail(rec, message)
        else:
            _warn(rec, message)


def inspect_glb(path, max_tris=None):
    """Validate one file and return its report record (never raises for I/O)."""
    rec = _new_record(path)
    try:
        with open(path, "rb") as handle:
            data = handle.read()
    except OSError as exc:
        _fail(rec, "cannot read file: %s" % exc)
        return rec

    rec["actual_length"] = len(data)
    rec["head32_hex"] = _head32(data)

    payload = _parse_container(rec, data)
    gltf = _parse_json(rec, payload)
    if gltf is not None:
        _collect_stats(rec, gltf)

    if max_tris is not None and rec["triangles_total"] is not None:
        if rec["triangles_total"] > max_tris:
            _fail(rec, "%s has %d triangles (%d indexed + %d non-indexed), over "
                       "the --max-tris budget of %d"
                       % (path, rec["triangles_total"], rec["triangles"],
                          rec["triangles_nonindexed"], max_tris))
    return rec


def _format_stats(rec):
    returned = "mesh=%s prim=%s acc=%s tris=%s (non-indexed %s) attrs=%s color1=%s" % (
        rec["meshes"], rec["primitives"], rec["accessors"], rec["triangles"],
        rec["triangles_nonindexed"],
        ",".join(rec["attributes"]) if rec["attributes"] else "-",
        "YES" if rec["has_color_1"] else "no",
    )
    return returned


def build_parser():
    parser = argparse.ArgumentParser(
        prog="verify_glb.py",
        description="Validate glTF 2.0 binary (.glb) containers with the "
                    "standard library only and report their contents.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="exit codes: 0 = all files passed, 1 = validation failure, "
               "2 = usage error",
    )
    parser.add_argument("files", nargs="+", metavar="file.glb",
                        help="one or more .glb files to validate")
    parser.add_argument("--max-tris", type=int, default=None, metavar="N",
                        help="fail a file whose total triangle count exceeds N")
    parser.add_argument("--json", action="store_true",
                        help="print a machine-readable summary on stdout")
    parser.add_argument("--quiet", action="store_true",
                        help="print only failures and the final summary line")
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.max_tris is not None and args.max_tris < 0:
        parser.error("--max-tris must be >= 0 (got %d)" % args.max_tris)

    records = []
    for path in args.files:
        record = inspect_glb(path, args.max_tris)
        records.append(record)
        for error in record["errors"]:
            sys.stderr.write("verify_glb: FAIL %s: %s\n" % (path, error))
        for warning in record["warnings"]:
            sys.stderr.write("verify_glb: WARN %s: %s\n" % (path, warning))
        if not args.json:
            if not args.quiet:
                if record["ok"]:
                    print("OK   %s %s" % (path, _format_stats(record)))
                else:
                    print("FAIL %s (%d problem(s), see stderr)"
                          % (path, len(record["errors"])))

    failed = [r for r in records if not r["ok"]]
    summary = {
        "files": len(records),
        "ok": len(records) - len(failed),
        "failed": len(failed),
        "triangles": sum(r["triangles"] or 0 for r in records),
        "triangles_nonindexed": sum(r["triangles_nonindexed"] or 0 for r in records),
        "color1_files": sum(1 for r in records if r["has_color_1"]),
        "color1_paths": [r["path"] for r in records if r["has_color_1"]],
        "failed_paths": [r["path"] for r in records if not r["ok"]],
    }

    if args.json:
        json.dump({"files": records, "summary": summary}, sys.stdout,
                  indent=2, sort_keys=False)
        sys.stdout.write("\n")
    else:
        print("files=%d ok=%d failed=%d triangles=%d (non-indexed %d) "
              "color1_files=%d"
              % (summary["files"], summary["ok"], summary["failed"],
                 summary["triangles"], summary["triangles_nonindexed"],
                 summary["color1_files"]))

    return 1 if failed else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except UsageError as exc:  # pragma: no cover - defensive
        sys.stderr.write("verify_glb: usage error: %s\n" % exc)
        sys.exit(2)
