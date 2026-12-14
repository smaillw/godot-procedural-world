"""当前资产库体检：对 121 个 GLB 逐个 prim 统计几何/材质/顶点色，并按
已知缺陷模式打标。只读，不改任何文件。

缺陷模式（都是本项目反复踩过的）：
  THIN     零厚度贴片：某一边 < 3 mm 且另一边 > 0.15 m（剪影式结构）
  LOWTRI   大尺寸低模：外接尺寸 > 1.0 m 但三角 < 200
  VCOL_OVER 顶点色有通道 > 1.0（被 UNORM 硬钳成白斑）
  VCOL_FLAT 顶点色近常数（无逐块变化 → "贴纸感"）
  EMISSIVE 自发光峰值 > 0.05（本项目规则：夜光靠颜色明度，不靠自发光）
  NOALPHA  COLOR_0.a 全 1（没烘 AO）
  DBL      双面材质
  ROUGH_NA roughness 未设（None）
用法：python audit_current.py [类别...]
"""
import json
import os
import struct
import sys

ROOT = r"D:\游戏\建模\godot\assets\models"
GODOT = r"D:\游戏\建模\godot"

COMP = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2),
        5123: ("H", 2), 5125: ("I", 4), 5126: ("f", 4)}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def read_glb(p):
    d = open(p, "rb").read()
    off, js, binb = 12, None, b""
    while off < len(d):
        clen, ctype = struct.unpack_from("<II", d, off)
        off += 8
        payload = d[off:off + clen]
        if ctype == 0x4E4F534A:
            js = json.loads(payload.decode("utf-8"))
        elif ctype == 0x004E4942:
            binb = payload
        off += clen
    return js, binb


NORM_MAX = {5121: 255.0, 5123: 65535.0}


def acc_data(js, binb, ai):
    """读 accessor。整型且 normalized=true 时按 glTF 规范归一化到 0..1
    （COLOR_0 用 ubyte/ushort + normalized 是常态，不归一化会把 249 读成"越界"）。"""
    a = js["accessors"][ai]
    bv = js["bufferViews"][a["bufferView"]]
    ct = a["componentType"]
    fmt, sz = COMP[ct]
    n = NCOMP[a["type"]]
    stride = bv.get("byteStride") or sz * n
    base = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    norm = a.get("normalized") and ct in NORM_MAX
    div = NORM_MAX.get(ct, 1.0) if norm else 1.0
    out = []
    for i in range(a["count"]):
        o = base + i * stride
        v = struct.unpack_from("<" + fmt * n, binb, o)
        out.append(tuple(x / div for x in v))
    return out


def main():
    cats = [a for a in sys.argv[1:] if not a.startswith("-")]
    if not cats:
        cats = sorted(d for d in os.listdir(ROOT)
                      if os.path.isdir(os.path.join(ROOT, d)))
    # 收集工程内所有脚本/场景/资源文本，用于"是否被引用"粗略判定
    reftext = []
    for dp, _dn, fns in os.walk(GODOT):
        if ".godot" in dp or "assets" in dp:
            continue
        for fn in fns:
            if fn.endswith((".gd", ".tscn", ".tres", ".gdshader")):
                try:
                    reftext.append(open(os.path.join(dp, fn), encoding="utf-8",
                                        errors="ignore").read())
                except OSError:
                    pass
    refs = "\n".join(reftext)

    rows = []
    flags_count = {}
    for c in cats:
        cdir = os.path.join(ROOT, c)
        if not os.path.isdir(cdir):
            continue
        for fn in sorted(os.listdir(cdir)):
            if not fn.endswith(".glb"):
                continue
            p = os.path.join(cdir, fn)
            stem = fn[:-4]
            try:
                js, binb = read_glb(p)
            except Exception as e:  # noqa: BLE001
                print("FAIL", c, fn, e)
                continue
            mats = js.get("materials", [])
            tris = 0
            mn = [1e9] * 3
            mx = [-1e9] * 3
            flags = set()
            vmax = 0.0
            vmin = 9.9
            alpha_all_one = True
            prims = []
            for mesh in js.get("meshes", []):
                for pr in mesh.get("primitives", []):
                    att = pr["attributes"]
                    idx = js["accessors"][pr["indices"]]["count"] if "indices" in pr else 0
                    tris += idx // 3
                    pos = acc_data(js, binb, att["POSITION"])
                    for v in pos:
                        for k in range(3):
                            mn[k] = min(mn[k], v[k])
                            mx[k] = max(mx[k], v[k])
                    mi = pr.get("material")
                    m = mats[mi] if mi is not None else {}
                    pbr = m.get("pbrMetallicRoughness", {})
                    em = m.get("emissiveFactor", [0, 0, 0])
                    emiss = max(em) if em else 0.0
                    if emiss > 0.05:
                        flags.add("EMISSIVE")
                    if m.get("doubleSided"):
                        flags.add("DBL")
                    if "roughnessFactor" not in pbr:
                        flags.add("ROUGH_NA")
                    if "COLOR_0" in att:
                        col = acc_data(js, binb, att["COLOR_0"])
                        for cc in col:
                            vmax = max(vmax, max(cc[:3]))
                            vmin = min(vmin, min(cc[:3]))
                            if len(cc) > 3 and cc[3] < 0.999:
                                alpha_all_one = False
                    prims.append((m.get("name", "?"), idx // 3))
            dim = [mx[k] - mn[k] for k in range(3)]
            sd = sorted(dim)
            maxdim = sd[2]
            if sd[0] < 0.003 and sd[2] > 0.15:
                flags.add("THIN")
            if maxdim > 1.0 and tris < 200:
                flags.add("LOWTRI")
            if vmax > 1.0001:
                flags.add("VCOL_OVER")
            if vmax - vmin < 0.04 and vmax > 0:
                flags.add("VCOL_FLAT")
            if alpha_all_one:
                flags.add("NOALPHA")
            used = stem in refs
            if not used:
                flags.add("UNREF")
            for f in flags:
                flags_count[f] = flags_count.get(f, 0) + 1
            rows.append(dict(cat=c, name=stem, tris=tris,
                             dim=[round(d, 3) for d in dim],
                             vmin=round(vmin, 3), vmax=round(vmax, 3),
                             flags=",".join(sorted(flags)), used=used))
    tot = sum(r["tris"] for r in rows)
    print("[audit] files=%d tris=%d" % (len(rows), tot))
    for k in sorted(flags_count):
        print("   %-10s %d" % (k, flags_count[k]))
    print()
    print("| 类别 | 资产 | tris | X×Y×Z (m) | vcol min/max | 标记 |")
    print("|---|---|---|---|---|---|")
    for r in sorted(rows, key=lambda r: (r["cat"], r["name"])):
        print("| %s | %s | %d | %s | %.2f/%.2f | %s |" %
              (r["cat"], r["name"], r["tris"], "×".join(str(d) for d in r["dim"]),
               r["vmin"], r["vmax"], r["flags"]))
    # 只列出有标记的
    print()
    print("### 有标记的资产")
    for r in sorted(rows, key=lambda r: r["flags"]):
        if r["flags"]:
            print("- %s/%s  tris=%d  dim=%s  vcol=%.2f–%.2f  **%s**" %
                  (r["cat"], r["name"], r["tris"], "×".join(str(d) for d in r["dim"]),
                   r["vmin"], r["vmax"], r["flags"]))


if __name__ == "__main__":
    main()