#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""p1_color0_ubyte4.py

把 assets/models/<类别>/*.glb 里的 COLOR_0 从 float(5126, VEC3=12 B/顶点)
转成 UNSIGNED_BYTE normalized VEC4(5121, 4 B/顶点)。

关键约束（本工具强制遵守）：
  * 只动 COLOR_0 的 accessor / 其承载的 bufferView；POSITION / NORMAL / INDICES
    以及任何其它 bufferView 的字节内容一个字节都不改（只可能因对齐而整体平移）。
  * 不动 .import、不动 .godot/、不删除任何文件。
  * 默认 dry-run，只有 --apply 才写盘。
  * 写盘前先备份 <name>.glb.bak-color0，备份永不覆盖（已存在且内容不同则报错）。
  * --restore 从备份回滚。

为什么是 VEC4 而不是 VEC3：
  glTF 2.0 要求顶点属性元素 4 字节对齐。VEC3 UNSIGNED_BYTE 是 3 B/元素，必须靠
  byteStride=4 补齐，磁盘占用仍是 4 B/顶点；VEC4 UNSIGNED_BYTE 天然 4 B 且合法，
  Godot 运行期 ARRAY_COLOR 本身就是 RGBA8，所以 VEC4 是与渲染表示一致的写法。
  两种写法省下的字节完全相同（每顶点 8 B）。--vec3 可切换成 VEC3+stride4 的写法。

用法：
  # 1) dry-run（默认）
  python tools/p1_color0_ubyte4.py --only assets/models/trees/oak.glb
  python tools/p1_color0_ubyte4.py --all

  # 2) 落盘
  python tools/p1_color0_ubyte4.py --only assets/models/trees/oak.glb --apply

  # 3) 逐顶点对比（转换前 vs 转换后）
  python tools/p1_color0_ubyte4.py --compare <before.glb> <after.glb>

  # 4) 回滚
  python tools/p1_color0_ubyte4.py --restore --only assets/models/trees/oak.glb
"""

from __future__ import annotations

import argparse
import json
import os
import struct
import sys
from pathlib import Path

GLB_MAGIC = 0x46546C67
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942
CT_FLOAT = 5126
CT_UBYTE = 5121
NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
CSIZE = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
BACKUP_SUFFIX = ".bak-color0"
DEFAULT_ROOT = r"D:\游戏\建模\godot"


class GlbError(Exception):
    pass


# --------------------------------------------------------------------------- GLB io


def load_glb(path):
    raw = Path(path).read_bytes()
    if len(raw) < 20:
        raise GlbError("file too small")
    magic, ver, total = struct.unpack_from("<III", raw, 0)
    if magic != GLB_MAGIC:
        raise GlbError("not a GLB (bad magic)")
    if ver != 2:
        raise GlbError("only glTF 2.0 GLB supported (version=%d)" % ver)
    if total != len(raw):
        # 宽容处理：真机上见过尾部被截断/追加的样本，这里只警告不拒绝
        sys.stderr.write("WARN %s: header length %d != file size %d\n" % (path, total, len(raw)))
    off = 12
    chunks = []
    while off + 8 <= len(raw):
        clen, ctype = struct.unpack_from("<II", raw, off)
        off += 8
        data = raw[off:off + clen]
        if len(data) != clen:
            raise GlbError("truncated chunk at %d" % off)
        chunks.append((ctype, data))
        off += clen
    if len(chunks) != 2:
        raise GlbError("expected exactly 2 chunks, got %d (%s)"
                       % (len(chunks), [hex(c[0]) for c in chunks]))
    if chunks[0][0] != CHUNK_JSON:
        raise GlbError("first chunk is not JSON")
    if chunks[1][0] != CHUNK_BIN:
        raise GlbError("second chunk is not BIN")
    doc = json.loads(chunks[0][1].decode("utf-8"))
    return doc, chunks[1][1]


def pack_glb(doc, binb):
    j = json.dumps(doc, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    if len(j) % 4:
        j += b" " * (4 - len(j) % 4)
    b = bytes(binb)
    if len(b) % 4:
        b += b"\x00" * (4 - len(b) % 4)
    total = 12 + 8 + len(j) + 8 + len(b)
    out = bytearray()
    out += struct.pack("<III", GLB_MAGIC, 2, total)
    out += struct.pack("<II", len(j), CHUNK_JSON)
    out += j
    out += struct.pack("<II", len(b), CHUNK_BIN)
    out += b
    return bytes(out)


# --------------------------------------------------------------------- accessors


def _acc_layout(doc, ai):
    a = doc["accessors"][ai]
    vi = a.get("bufferView")
    if vi is None:
        raise GlbError("accessor %d has no bufferView" % ai)
    v = doc["bufferViews"][vi]
    ct = a["componentType"]
    n = NC[a["type"]]
    if ct not in CSIZE:
        raise GlbError("accessor %d: unsupported componentType %d" % (ai, ct))
    elem = CSIZE[ct] * n
    stride = v.get("byteStride") or elem
    base = v.get("byteOffset", 0) + a.get("byteOffset", 0)
    return a, v, vi, ct, n, elem, stride, base


def read_color_accessor(doc, binb, ai):
    """返回 [(r,g,b,a_float), ...]；只支持 float 与 normalized ubyte。"""
    a, v, vi, ct, n, elem, stride, base = _acc_layout(doc, ai)
    cnt = a["count"]
    out = []
    if ct == CT_FLOAT:
        for i in range(cnt):
            c = struct.unpack_from("<%df" % n, binb, base + i * stride)
            out.append((float(c[0]), float(c[1]), float(c[2]),
                        float(c[3]) if n == 4 else 1.0))
    elif ct == CT_UBYTE:
        norm = bool(a.get("normalized"))
        for i in range(cnt):
            c = struct.unpack_from("<%dB" % n, binb, base + i * stride)
            if norm:
                c = tuple(x / 255.0 for x in c)
            out.append((float(c[0]), float(c[1]), float(c[2]),
                        float(c[3]) if n == 4 else 1.0))
    else:
        raise GlbError("accessor %d: unsupported color componentType %d" % (ai, ct))
    return out


def decode_color0_map(path):
    """{(mesh_index, prim_index): [(r,g,b,a), ...]}"""
    doc, binb = load_glb(path)
    out = {}
    for mi, m in enumerate(doc.get("meshes", [])):
        for pi, p in enumerate(m.get("primitives", [])):
            ai = (p.get("attributes") or {}).get("COLOR_0")
            if ai is None:
                continue
            out[(mi, pi)] = read_color_accessor(doc, binb, ai)
    return out


# ------------------------------------------------------------------- conversion


def _quant(v):
    if v < 0.0:
        v = 0.0
    elif v > 1.0:
        v = 1.0
    return int(v * 255.0 + 0.5)


def _fmt3(xs):
    return "(" + ", ".join("%.6f" % x for x in xs) + ")"


def convert_doc(doc, binb, vec="VEC4", skip_oob=False):
    """返回 (new_doc, new_bin, stats) 或 (None, None, stats) 表示无可转换项。

    skip_oob=True 时，只要该文件任一 COLOR_0 分量越出 [0,1] 就整体跳过（不落盘），
    因为 uint8/uint16 normalized 的上限都是 1.0，越界值只能被钳制、无法无损表达。
    """
    if len(doc.get("buffers", [])) != 1:
        raise GlbError("expected exactly 1 buffer, got %d" % len(doc.get("buffers", [])))
    if doc["buffers"][0].get("uri"):
        raise GlbError("buffer has uri (not self-contained GLB)")
    accessors = doc["accessors"]
    views = doc["bufferViews"]

    color_ai = set()
    for m in doc.get("meshes", []):
        for p in m.get("primitives", []):
            ai = (p.get("attributes") or {}).get("COLOR_0")
            if ai is not None:
                color_ai.add(ai)

    st = {
        "color_accessors": len(color_ai),
        "converted": 0,
        "already_ubyte": 0,
        "skipped_other": [],
        "oob_clamped": 0,
        "oob_overshoot": 0.0,
        "oob_worst_value": 0.0,
        "oob_by_channel": [0, 0, 0, 0],
        "verts": 0,
        "bytes_before": 0,
        "bytes_after": 0,
        "max_abs_err": 0.0,
        "sum_abs_err": 0.0,
        "err_samples": 0,
        "channel_sum_before": [0.0, 0.0, 0.0, 0.0],
        "channel_sum_after": [0.0, 0.0, 0.0, 0.0],
        "min_before": [1.0, 1.0, 1.0, 1.0],
        "max_before": [0.0, 0.0, 0.0, 0.0],
        "min_after": [1.0, 1.0, 1.0, 1.0],
        "max_after": [0.0, 0.0, 0.0, 0.0],
        "interleaved_views": 0,
        "shared_views": 0,
        "new_buffer_views": 0,
    }
    if not color_ai:
        st["note"] = "no COLOR_0"
        return None, None, st

    # 每个 bufferView 被哪些 accessor 引用
    view_users = {}
    for i, a in enumerate(accessors):
        vi = a.get("bufferView")
        if vi is not None:
            view_users.setdefault(vi, []).append(i)
    # 被 image/其它非 accessor 使用的 bufferView 绝不能原地重写
    non_acc_views = set()
    for im in doc.get("images", []) or []:
        if im.get("bufferView") is not None:
            non_acc_views.add(im["bufferView"])

    plan = []  # (ai, new_bytes, quant_min, quant_max)
    for ai in sorted(color_ai):
        a = accessors[ai]
        ct = a["componentType"]
        t = a["type"]
        if ct == CT_UBYTE and t == "VEC4":
            st["already_ubyte"] += 1
            continue
        if ct != CT_FLOAT:
            st["skipped_other"].append({"accessor": ai, "componentType": ct, "type": t})
            continue
        n = NC[t]
        cnt = a["count"]
        st["bytes_before"] += CSIZE[ct] * n * cnt
        cols = read_color_accessor(doc, binb, ai)
        buf = bytearray()
        qmin = [255, 255, 255, 255]
        qmax = [0, 0, 0, 0]
        for c in cols:
            if n == 3:
                c4 = (c[0], c[1], c[2], 1.0)
            else:
                c4 = c
            q = []
            for k in range(4):
                if c4[k] < 0.0 or c4[k] > 1.0:
                    st["oob_clamped"] += 1
                    st["oob_by_channel"][k] += 1
                    over = abs(c4[k] - min(1.0, max(0.0, c4[k])))
                    if over > st["oob_overshoot"]:
                        st["oob_overshoot"] = over
                        st["oob_worst_value"] = c4[k]
                qi = _quant(c4[k])
                q.append(qi)
                if qi < qmin[k]:
                    qmin[k] = qi
                if qi > qmax[k]:
                    qmax[k] = qi
                d = abs(qi / 255.0 - c4[k])
                if d > st["max_abs_err"]:
                    st["max_abs_err"] = d
                st["sum_abs_err"] += d
                st["err_samples"] += 1
                st["channel_sum_before"][k] += c4[k]
                st["channel_sum_after"][k] += qi / 255.0
                if c4[k] < st["min_before"][k]:
                    st["min_before"][k] = c4[k]
                if c4[k] > st["max_before"][k]:
                    st["max_before"][k] = c4[k]
                if qi / 255.0 < st["min_after"][k]:
                    st["min_after"][k] = qi / 255.0
                if qi / 255.0 > st["max_after"][k]:
                    st["max_after"][k] = qi / 255.0
            buf += bytes(q)
        st["verts"] += cnt
        st["bytes_after"] += 4 * cnt
        st["converted"] += 1
        plan.append((ai, bytes(buf), [x / 255.0 for x in qmin], [x / 255.0 for x in qmax]))

    if skip_oob and st["oob_clamped"] > 0:
        # 整体跳过：把"已量化"的统计清掉，避免它被算进可转桶（字节口径本来就未变）
        st["skipped_oob"] = True
        st["skipped_verts"] = st["verts"]
        st["converted"] = 0
        st["verts"] = 0
        st["bytes_after"] = 0
        st["note"] = ("skipped_oob: %d out-of-range components, worst=%.6f (%.3f/255), by_channel=%s"
                      % (st["oob_clamped"], st["oob_worst_value"],
                         st["oob_overshoot"] * 255.0, st["oob_by_channel"]))
        return None, None, st

    if not plan:
        st["note"] = "nothing convertible"
        return None, None, st

    # 现有 bufferView 的数据副本
    view_data = {}
    for vi, v in enumerate(views):
        o = v.get("byteOffset", 0)
        view_data[vi] = bytearray(binb[o:o + v["byteLength"]])

    by_view = {}
    for rec in plan:
        vi = accessors[rec[0]]["bufferView"]
        by_view.setdefault(vi, []).append(rec)

    new_views = []  # (dict, bytes)
    for vi, recs in by_view.items():
        recs.sort(key=lambda r: accessors[r[0]].get("byteOffset", 0))
        mine = {r[0] for r in recs}
        others = [i for i in view_users.get(vi, []) if i not in mine]
        if vi in non_acc_views:
            others.append(-1)  # 被 image 等非 accessor 引用，强制走拆分路径
        if views[vi].get("byteStride"):
            st["interleaved_views"] += 1
        packed = bytearray()
        offsets = {}
        for rec in recs:
            offsets[rec[0]] = len(packed)
            packed += rec[1]

        if not others:
            # 这个 bufferView 只承载 COLOR_0：原地重写，节省是真实的
            view_data[vi] = packed
            for ai, *_ in recs:
                a = accessors[ai]
                a["byteOffset"] = offsets[ai]
                a["componentType"] = CT_UBYTE
                a["type"] = vec
                a["normalized"] = True
            views[vi].pop("byteStride", None)
        else:
            # 交错/共享：拆出去，原 bufferView 原封不动
            st["shared_views"] += 1
            nv = {"buffer": views[vi]["buffer"], "byteLength": len(packed)}
            if "target" in views[vi]:
                nv["target"] = views[vi]["target"]
            new_views.append((nv, packed))
            nvi = len(views) + len(new_views) - 1
            for ai, *_ in recs:
                a = accessors[ai]
                a["bufferView"] = nvi
                a["byteOffset"] = offsets[ai]
                a["componentType"] = CT_UBYTE
                a["type"] = vec
                a["normalized"] = True
            st["new_buffer_views"] += 1

    st["rewritten_in_place"] = len(by_view) - st["new_buffer_views"]

    for nv, packed in new_views:
        view_data[len(views)] = packed
        views.append(nv)

    # 重排 BIN：每个 bufferView 4 字节对齐
    out = bytearray()
    for vi in range(len(views)):
        pad = (-len(out)) % 4
        if pad:
            out += b"\x00" * pad
        views[vi]["byteOffset"] = len(out)
        data = view_data[vi]
        views[vi]["byteLength"] = len(data)
        out += data
    pad = (-len(out)) % 4
    if pad:
        out += b"\x00" * pad

    # normalized 后 min/max 必须与量化数据一致，否则校验器会报 ACCESSOR_MIN_MISMATCH
    for ai, _nb, qmin, qmax in plan:
        a = accessors[ai]
        if vec == "VEC4":
            mn, mx = list(qmin), list(qmax)
        else:
            mn, mx = qmin[:3], qmax[:3]
        if "min" in a or "max" in a:
            a["min"] = mn
            a["max"] = mx

    doc["buffers"][0]["byteLength"] = len(out)
    return doc, bytes(out), st


# ----------------------------------------------------------------------- targets


def resolve_targets(root, args):
    rootp = Path(root)
    if args.only:
        out = []
        for item in args.only:
            p = Path(item)
            if not p.is_absolute():
                p = rootp / item
            if p.is_dir():
                out += sorted(p.glob("*.glb"))
            elif p.is_file():
                out.append(p)
            else:
                sys.stderr.write("WARN target not found: %s\n" % p)
        return out
    if args.category:
        out = []
        for cat in args.category:
            d = rootp / "assets" / "models" / cat
            if not d.is_dir():
                sys.stderr.write("WARN category dir not found: %s\n" % d)
                continue
            out += sorted(d.glob("*.glb"))
        return out
    if args.all:
        return sorted((rootp / "assets" / "models").glob("*/*.glb"))
    return []


def rel_of(root, p):
    try:
        return str(Path(p).resolve().relative_to(Path(root).resolve())).replace("\\", "/")
    except Exception:
        return str(p)


# ------------------------------------------------------------------------ actions


def do_restore(root, targets):
    n = 0
    for p in targets:
        bak = Path(str(p) + BACKUP_SUFFIX)
        if not bak.is_file():
            print("RESTORE_SKIP no backup: %s" % rel_of(root, p))
            continue
        data = bak.read_bytes()
        tmp = str(p) + ".tmp"
        Path(tmp).write_bytes(data)
        os.replace(tmp, str(p))
        print("RESTORE_OK %s <- %s (%d B)" % (rel_of(root, p), bak.name, len(data)))
        n += 1
    print("RESTORE_SUMMARY restored=%d" % n)
    return 0


def do_compare(before, after):
    a = decode_color0_map(before)
    b = decode_color0_map(after)
    if set(a) != set(b):
        print("COMPARE_ERROR primitive sets differ: only_before=%s only_after=%s"
              % (sorted(set(a) - set(b)), sorted(set(b) - set(a))))
        return 2
    worst = 0.0
    worst_where = None
    total = 0
    acc = 0.0
    drift = [0.0, 0.0, 0.0, 0.0]
    over_1_255 = 0
    for key in sorted(a):
        ca, cb = a[key], b[key]
        if len(ca) != len(cb):
            print("COMPARE_ERROR %s vertex count %d vs %d" % (key, len(ca), len(cb)))
            return 2
        for i, (x, y) in enumerate(zip(ca, cb)):
            for k in range(4):
                d = abs(x[k] - y[k])
                acc += d
                total += 1
                drift[k] += y[k] - x[k]
                if d > worst:
                    worst = d
                    worst_where = (key, i, "rgba"[k])
                if d > 1.0 / 255.0:
                    over_1_255 += 1
    nv = sum(len(v) for v in a.values())
    print("COMPARE ok prims=%d verts=%d samples=%d" % (len(a), nv, total))
    print("COMPARE max_abs_err=%.9f (%.6f/255) at %s" % (worst, worst * 255.0, worst_where))
    print("COMPARE mean_abs_err=%.9f (%.6f/255)" % (acc / total if total else 0.0,
                                                    (acc / total if total else 0.0) * 255.0))
    print("COMPARE mean_drift_rgba=(%.9f,%.9f,%.9f,%.9f)"
          % tuple(drift[k] / nv if nv else 0.0 for k in range(4)))
    print("COMPARE samples_over_1_255=%d" % over_1_255)
    print("COMPARE verdict=%s" % ("IDENTICAL_FLOAT" if worst == 0.0 else
                                  ("WITHIN_HALF_STEP" if worst <= 1.0 / 510.0 + 1e-9 else
                                   ("WITHIN_1_255" if worst <= 1.0 / 255.0 + 1e-9 else "EXCEEDS_1_255"))))
    return 0 if worst <= 1.0 / 255.0 + 1e-9 else 1


def do_convert(root, targets, args):
    rows = []
    total_before = total_after = 0
    n_apply = 0
    rc = 0
    tags = {}
    for spec in (getattr(args, "tag", None) or []):
        k, _, v = spec.partition("=")
        tags[k.replace("\\", "/")] = v or "tagged"
    for p in targets:
        row = {"file": rel_of(root, p), "ok": False}
        if row["file"] in tags:
            row["tag"] = tags[row["file"]]
        try:
            before_bytes = p.stat().st_size
            doc, binb = load_glb(p)
            ndoc, nbin, st = convert_doc(doc, binb, vec=args.vec,
                                         skip_oob=getattr(args, "skip_oob", False))
            row.update(st)
            if ndoc is None:
                row["ok"] = True
                row["note"] = st.get("note", "no-op")
                row["bytes_before"] = before_bytes
                row["bytes_after"] = before_bytes
                row["saved"] = 0
                rows.append(row)
                total_before += before_bytes
                total_after += before_bytes
                if not args.quiet:
                    if st.get("skipped_oob"):
                        print("SKIP_OOB %s  comps=%d worst=%.6f (%.3f/255) rgba=%s%s"
                              % (row["file"], st["oob_clamped"], st["oob_worst_value"],
                                 st["oob_overshoot"] * 255.0, st["oob_by_channel"],
                                 ("  [%s]" % row["tag"]) if row.get("tag") else ""))
                    else:
                        print("NOOP %s (%s)" % (row["file"], row["note"]))
                continue
            out = pack_glb(ndoc, nbin)
            row["bytes_before"] = before_bytes
            row["bytes_after"] = len(out)
            row["saved"] = before_bytes - len(out)
            # 自检：新文件必须能被自己重新解析且 COLOR_0 全为 ubyte VEC4
            tmp = str(p) + ".selftest"
            Path(tmp).write_bytes(out)
            try:
                rdoc, rbin = load_glb(tmp)
                bad = 0
                for m in rdoc.get("meshes", []):
                    for pr in m.get("primitives", []):
                        ai = (pr.get("attributes") or {}).get("COLOR_0")
                        if ai is None:
                            continue
                        a = rdoc["accessors"][ai]
                        if not (a["componentType"] == CT_UBYTE and a["type"] == "VEC4"
                                and a.get("normalized")):
                            bad += 1
                row["selftest_bad_color_accessors"] = bad
                if bad:
                    raise GlbError("selftest: %d COLOR_0 accessors not ubyte VEC4" % bad)
            finally:
                try:
                    os.remove(tmp)
                except OSError:
                    pass
            if args.apply:
                bak = Path(str(p) + BACKUP_SUFFIX)
                if bak.is_file():
                    if bak.read_bytes() != p.read_bytes():
                        raise GlbError("backup exists and differs: %s" % bak.name)
                else:
                    bak.write_bytes(p.read_bytes())
                tmp = str(p) + ".tmp"
                Path(tmp).write_bytes(out)
                os.replace(tmp, str(p))
                row["applied"] = True
                row["backup"] = bak.name
                n_apply += 1
            else:
                row["applied"] = False
            row["ok"] = True
            total_before += before_bytes
            total_after += len(out)
            if not args.quiet:
                print("%s %s  %d -> %d B (saved %d)  accs=%d verts=%d max_err=%.6f/255"
                      % ("APPLY " if args.apply else "DRYRUN", row["file"],
                         before_bytes, len(out), row["saved"],
                         st["converted"], st["verts"], st["max_abs_err"] * 255.0))
                print("       colour BEFORE min=%s max=%s mean=%s"
                      % (_fmt3(st["min_before"]), _fmt3(st["max_before"]),
                         _fmt3([st["channel_sum_before"][k] / st["verts"] for k in range(4)])))
                print("       colour AFTER  min=%s max=%s mean=%s"
                      % (_fmt3(st["min_after"]), _fmt3(st["max_after"]),
                         _fmt3([st["channel_sum_after"][k] / st["verts"] for k in range(4)])))
                if st["oob_clamped"]:
                    print("       WARN out-of-range colour components CLAMPED: %d  "
                          "(worst overshoot %.6f => %.3f/255, colour=%.6f)"
                          % (st["oob_clamped"], st["oob_overshoot"],
                             st["oob_overshoot"] * 255.0, st["oob_worst_value"]))
                    print("       WARN per-channel out-of-range counts rgba=%s"
                          % (st["oob_by_channel"],))
            rows.append(row)
        except Exception as e:  # noqa: BLE001
            row["error"] = "%s: %s" % (type(e).__name__, e)
            rows.append(row)
            print("FAIL %s  %s" % (row.get("file"), row["error"]))
            rc = 1
    ok = [r for r in rows if r.get("ok")]
    tagged = [r for r in rows if r.get("tag")]
    conv = [r for r in ok if r.get("converted") and not r.get("tag")]
    skipped = [r for r in ok if r.get("skipped_oob") and not r.get("tag")]
    print("")
    print("SUMMARY files=%d ok=%d converted=%d applied=%d" % (len(rows), len(ok), len(conv), n_apply))
    if skipped or tagged:
        print("SUMMARY skipped_oob=%d skipped_bytes=%d convertible=%d convertible_bytes=%d"
              % (len(skipped), sum(r["bytes_before"] for r in skipped),
                 len(conv), sum(r["bytes_before"] for r in conv)))
        print("SUMMARY tagged=%d tagged_bytes=%d (excluded from both buckets)"
              % (len(tagged), sum(r["bytes_before"] for r in tagged)))
    print("SUMMARY bytes_before=%d bytes_after=%d saved=%d (%.3f MiB)"
          % (total_before, total_after, total_before - total_after,
             (total_before - total_after) / 1048576.0))
    print("SUMMARY verts_converted=%d accessors_converted=%d"
          % (sum(r.get("verts", 0) for r in conv), sum(r.get("converted", 0) for r in conv)))
    if conv:
        print("SUMMARY max_abs_err=%.9f (%.6f/255)"
              % (max(r["max_abs_err"] for r in conv),
                 max(r["max_abs_err"] for r in conv) * 255.0))
    if args.json_out:
        Path(args.json_out).write_text(
            json.dumps({"mode": "apply" if args.apply else "dryrun",
                        "vec": args.vec, "rows": rows,
                        "total_before": total_before, "total_after": total_after,
                        "saved": total_before - total_after}, ensure_ascii=False, indent=1),
            encoding="utf-8")
        print("SUMMARY json=%s" % args.json_out)
    return rc


# ---------------------------------------------------------------- COLOR_1 report


def do_color1_report(root, targets, args):
    """只读：统计 COLOR_1 的体量与可回收性。不写任何文件。"""
    rows = []
    total_b = total_v = total_p = shared_p = 0
    for p in targets:
        doc, binb = load_glb(p)
        accs = doc.get("accessors", [])
        view_users = {}
        for i, a in enumerate(accs):
            vi = a.get("bufferView")
            if vi is not None:
                view_users.setdefault(vi, []).append(i)
        fb = fv = fp = fs = 0
        for m in doc.get("meshes", []):
            for pr in m.get("primitives", []):
                ai = (pr.get("attributes") or {}).get("COLOR_1")
                if ai is None:
                    continue
                a = accs[ai]
                n = NC[a["type"]]
                fb += CSIZE[a["componentType"]] * n * a["count"]
                fv += a["count"]
                fp += 1
                if len(view_users.get(a.get("bufferView"), [])) > 1:
                    fs += 1
        if fp:
            rows.append({"file": rel_of(root, p), "prims": fp, "verts": fv,
                         "bytes": fb, "shared_view_prims": fs})
            total_b += fb
            total_v += fv
            total_p += fp
            shared_p += fs
    rows.sort(key=lambda r: -r["bytes"])
    for r in rows:
        print("COLOR1 %-56s prims=%-3d verts=%-8d bytes=%-8d shared_view_prims=%d"
              % (r["file"], r["prims"], r["verts"], r["bytes"], r["shared_view_prims"]))
    print("")
    print("COLOR1_SUMMARY files=%d prims=%d verts=%d bytes=%d (%.3f MiB) shared_view_prims=%d"
          % (len(rows), total_p, total_v, total_b, total_b / 1048576.0, shared_p))
    print("COLOR1_NOTE  shared_view_prims>0 表示该 COLOR_1 的 bufferView 与其它 accessor 共用，"
          "真正能回收的字节会小于 bytes")
    print("COLOR1_NOTE  DRY-RUN ONLY：本次不删除任何数据（未授权）；删除需 --apply-drop 且由人工批准")
    if args.json_out:
        Path(args.json_out).write_text(
            json.dumps({"mode": "color1-dryrun", "files": len(rows), "prims": total_p,
                        "verts": total_v, "bytes": total_b,
                        "shared_view_prims": shared_p, "rows": rows},
                       ensure_ascii=False, indent=1),
            encoding="utf-8")
        print("COLOR1_JSON json=%s" % args.json_out)
    return 0


# --------------------------------------------------------------------------- main


def main(argv=None):
    ap = argparse.ArgumentParser(description="Convert glTF COLOR_0 float -> ubyte")
    ap.add_argument("--root", default=DEFAULT_ROOT)
    ap.add_argument("--only", action="append", default=[], metavar="PATH",
                    help="glb 路径（相对工程根或绝对），可重复；也可给目录")
    ap.add_argument("--category", action="append", default=[], metavar="NAME")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--restore", action="store_true")
    ap.add_argument("--compare", nargs=2, metavar=("BEFORE", "AFTER"))
    ap.add_argument("--vec", choices=["VEC4", "VEC3"], default="VEC4")
    ap.add_argument("--skip-oob", action="store_true",
                    help="只转 COLOR_0 全部分量都在 [0,1] 的文件；越界文件整体跳过（保持 float）")
    ap.add_argument("--drop-color1", action="store_true",
                    help="只读统计 COLOR_1 体量（dry-run，绝不删除）")
    ap.add_argument("--tag", action="append", default=[], metavar="PATH=LABEL",
                    help="给单个文件打标（如 replaced_later），打标文件不计入可转/跳过桶")
    ap.add_argument("--json-out", default=None)
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args(argv)

    if args.compare:
        return do_compare(args.compare[0], args.compare[1])

    targets = resolve_targets(args.root, args)
    if not targets:
        sys.stderr.write("ERROR no targets; use --only / --category / --all\n")
        return 2

    if args.drop_color1:
        if args.apply:
            sys.stderr.write("ERROR --drop-color1 目前只允许 dry-run（未获删除授权）\n")
            return 2
        return do_color1_report(args.root, targets, args)

    if args.restore:
        return do_restore(args.root, targets)
    return do_convert(args.root, targets, args)


if __name__ == "__main__":
    sys.exit(main())
