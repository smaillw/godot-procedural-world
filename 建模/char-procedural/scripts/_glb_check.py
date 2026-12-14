"""GLB 权威校验：逐件读 JSON+BIN，输出验收需要的硬数字。

覆盖：图元数 / 三角数 / 材质名 / 每个 primitive 的属性键（确认有 COLOR_0、
无 TEXCOORD_*、无 COLOR_1）/ COLOR_0 每通道与明度(最亮通道)范围 /
baseColorFactor / 是否残留 *_Outline 节点 / 全局 bbox（POSITION min/max）。
"""
import json
import os
import struct
import sys

CT = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2),
      5125: ("I", 4), 5126: ("f", 4)}
NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def parse(path):
    with open(path, "rb") as f:
        raw = f.read()
    assert raw[:4] == b"glTF", "not a GLB"
    off, js, binc = 12, None, b""
    while off < len(raw):
        ln, ty = struct.unpack_from("<II", raw, off)
        chunk = raw[off + 8:off + 8 + ln]
        if ty == 0x4E4F534A:
            js = json.loads(chunk.decode("utf-8"))
        elif ty == 0x004E4942:
            binc = chunk
        off += 8 + ln + ((4 - ln % 4) % 4 if ln % 4 else 0)
    return js, binc


def acc_floats(js, binc, idx):
    a = js["accessors"][idx]
    bv = js["bufferViews"][a["bufferView"]]
    fmt, sz = CT[a["componentType"]]
    n = NC[a["type"]]
    stride = bv.get("byteStride") or (sz * n)
    base = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    norm = a.get("normalized", False)
    maxv = 255.0 if a["componentType"] == 5121 else 65535.0
    out = []
    for i in range(a["count"]):
        vals = struct.unpack_from("<" + fmt * n, binc, base + i * stride)
        if norm:
            vals = tuple(v / maxv for v in vals)
        out.append(vals)
    return out


def report(path):
    js, binc = parse(path)
    name = os.path.basename(path)
    prims, tris = 0, 0
    attrs = {}
    lo = [9e9] * 3
    hi = [-9e9] * 3
    cmin = [9e9] * 4
    cmax = [-9e9] * 4
    lmin, lmax = 9e9, -9e9
    missing = []
    uv = 0
    mats_used = []
    for mi, mesh in enumerate(js.get("meshes", [])):
        for prim in mesh["primitives"]:
            prims += 1
            at = prim["attributes"]
            for k in at:
                attrs[k] = attrs.get(k, 0) + 1
            if "COLOR_0" not in at:
                missing.append((mesh.get("name"), prim.get("material")))
            if any(k.startswith("TEXCOORD") for k in at):
                uv += 1
            if "indices" in prim:
                tris += js["accessors"][prim["indices"]]["count"] // 3
            else:
                tris += js["accessors"][at["POSITION"]]["count"] // 3
            pa = js["accessors"][at["POSITION"]]
            if "min" in pa:
                for i in range(3):
                    lo[i] = min(lo[i], pa["min"][i])
                    hi[i] = max(hi[i], pa["max"][i])
            if prim.get("material") is not None:
                nm = js["materials"][prim["material"]].get("name", "?")
                if nm not in mats_used:
                    mats_used.append(nm)
            if "COLOR_0" in at:
                for c in acc_floats(js, binc, at["COLOR_0"]):
                    for i in range(3):
                        cmin[i] = min(cmin[i], c[i])
                        cmax[i] = max(cmax[i], c[i])
                    lm = max(c[0], c[1], c[2])
                    lmin, lmax = min(lmin, lm), max(lmax, lm)
    bcf = []
    for m in js.get("materials", []):
        b = m.get("pbrMetallicRoughness", {}).get("baseColorFactor", [1, 1, 1, 1])
        bcf.append((m.get("name", "?"), [round(v, 3) for v in b]))
    outlines = [n.get("name") for n in js.get("nodes", [])
                if "_Outline" in (n.get("name") or "")]
    print(f"[{name}] prims={prims} tris={tris} mats={len(mats_used)} {mats_used}")
    print(f"    attrs={attrs} uv_prims={uv} missing_COLOR_0={missing}")
    print(f"    bbox_min=({lo[0]:.4f},{lo[1]:.4f},{lo[2]:.4f}) "
          f"bbox_max=({hi[0]:.4f},{hi[1]:.4f},{hi[2]:.4f}) "
          f"size=({hi[0]-lo[0]:.3f},{hi[1]-lo[1]:.3f},{hi[2]-lo[2]:.3f})")
    print(f"    COLOR_0 rgbmin=({cmin[0]:.3f},{cmin[1]:.3f},{cmin[2]:.3f}) "
          f"rgbmax=({cmax[0]:.3f},{cmax[1]:.3f},{cmax[2]:.3f}) "
          f"lum=[{lmin:.3f},{lmax:.3f}]")
    print(f"    baseColorFactor={bcf}")
    print(f"    outline_nodes={outlines if outlines else 'none'} "
          f"nodes={len(js.get('nodes', []))} meshes={len(js.get('meshes', []))}")


if __name__ == "__main__":
    d = r"D:\游戏\建模\godot\assets\models\chars"
    for f in (sys.argv[1:] or sorted(os.listdir(d))):
        p = f if os.path.isabs(f) else os.path.join(d, f)
        if p.endswith(".glb"):
            report(p)