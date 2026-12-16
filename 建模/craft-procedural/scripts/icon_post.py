# -*- coding: utf-8 -*-
"""图标后处理：512 原图 → 256 成品 + 320 微光 + 校验 + 总览页。

icon_rebuild.py 只负责「建模 + 渲染」，成品口径全部收在这一步：

  1. 预乘 alpha 的 LANCZOS 下采样 512 → 256（不预乘会在边缘留一圈黑灰毛边）；
  2. 写 assets/icons/craft3d/<id>.png（ItemDB.icon_path 的首选目录）；
  3. 按新剪影重烘 assets/icons/craft3d_glow/<id>.png（320 画布 = 256 + 32 边距）；
  4. 校验：256×256 / RGBA / 四角全透明 / 四周 ≥4 px 安全边 / 主体占比；
  5. 出带 ID 的总览 page。

运行：
  python icon_post.py --raw /tmp/iconwork/raw512 \
      --out  建模/godot/assets/icons/craft3d \
      --glow 建模/godot/assets/icons/craft3d_glow \
      --sheet 建模/craft-procedural/previews/2026-12-16-icons
"""
import argparse
import json
import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

GLOW_COLOR = (255, 237, 204)   # 与旧微光同色：暖奶油，压暗底 UI 不刺眼
GLOW_R = 9                     # 320 画布上的模糊半径
CELL = 190


def font(sz):
    for p in ("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
              "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf"):
        if os.path.exists(p):
            return ImageFont.truetype(p, sz)
    return ImageFont.load_default()


def resize_rgba(im, size=(256, 256)):
    """预乘 alpha 的 LANCZOS 缩放，再反预乘 —— 边缘不会出现黑灰毛刺。"""
    r, g, b, a = im.split()
    zero = Image.new("L", im.size, 0)
    pm = [Image.composite(c, zero, a) for c in (r, g, b)]
    small = Image.merge("RGBA", (pm[0], pm[1], pm[2], a)).resize(size, Image.LANCZOS)
    pr, pg, pb, pa = small.split()
    z2 = Image.new("L", size, 0)
    out = Image.merge("RGBA", (Image.composite(pr, z2, pa),
                               Image.composite(pg, z2, pa),
                               Image.composite(pb, z2, pa), pa))
    px, ap = out.load(), pa.load()
    for y in range(size[1]):
        for x in range(size[0]):
            av = ap[x, y]
            if av == 0:
                px[x, y] = (0, 0, 0, 0)
                continue
            r0, g0, b0, _ = px[x, y]
            k = 255.0 / av
            px[x, y] = (min(255, int(r0 * k)), min(255, int(g0 * k)),
                        min(255, int(b0 * k)), av)
    return out


def make_glow(icon, dst):
    canvas = Image.new("RGBA", (320, 320), (0, 0, 0, 0))
    canvas.alpha_composite(icon, (32, 32))
    glow = Image.new("RGBA", (320, 320), GLOW_COLOR + (255,))
    glow.putalpha(canvas.getchannel("A").filter(ImageFilter.GaussianBlur(GLOW_R)))
    glow.save(dst, optimize=True)


def metrics(im):
    a = im.getchannel("A")
    bbox = a.getbbox()
    w, h = im.size
    if bbox is None:
        return {"empty": True}
    bw, bh = bbox[2] - bbox[0], bbox[3] - bbox[1]
    return {
        "size": list(im.size), "mode": im.mode, "bbox": list(bbox),
        "fill": round(max(bw, bh) / w, 3),
        "margin": [bbox[0], bbox[1], w - bbox[2], h - bbox[3]],
        "corner_alpha": [a.getpixel(p) for p in
                         ((0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1))],
        "black_px": sum(1 for p in im.getdata() if p[3] > 128 and sum(p[:3]) < 24),
    }


def overview(paths, out_png, title):
    cols = 8
    rows = (len(paths) + cols - 1) // cols
    sheet = Image.new("RGBA", (cols * CELL, rows * (CELL + 24) + 34), (22, 26, 31, 255))
    d = ImageDraw.Draw(sheet)
    d.text((10, 8), title, fill=(232, 226, 210, 255), font=font(18))
    for i, (name, p) in enumerate(paths):
        im = Image.open(p).convert("RGBA").resize((CELL, CELL), Image.LANCZOS)
        x, y = (i % cols) * CELL, 34 + (i // cols) * (CELL + 24)
        sheet.alpha_composite(im, (x, y))
        d.text((x + 6, y + CELL + 3), name, fill=(196, 198, 190, 255), font=font(14))
    sheet.convert("RGB").save(out_png)
    return sheet.size


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--raw", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--glow", required=True)
    ap.add_argument("--sheet", required=True)
    ap.add_argument("--order", default="", help="逗号分隔的 ID 顺序（总览页用）")
    a = ap.parse_args()
    for p in (a.out, a.glow, a.sheet):
        os.makedirs(p, exist_ok=True)

    names = sorted(f[:-4] for f in os.listdir(a.raw)
                   if f.endswith(".png") and not f.startswith("_"))
    report = []
    for n in names:
        im = resize_rgba(Image.open(os.path.join(a.raw, n + ".png")).convert("RGBA"))
        im.save(os.path.join(a.out, n + ".png"), optimize=True)
        make_glow(im, os.path.join(a.glow, n + ".png"))
        m = metrics(im)
        m["id"] = n
        m["bytes"] = os.path.getsize(os.path.join(a.out, n + ".png"))
        report.append(m)

    order = [x.strip() for x in a.order.split(",") if x.strip()]
    seq = [x for x in order if x in names] + [x for x in names if x not in order]
    overview([(n, os.path.join(a.out, n + ".png")) for n in seq],
             os.path.join(a.sheet, "sheet_icons_after.png"),
             "2026-12-16 item icons  %d pcs  256x256 RGBA" % len(seq))

    with open(os.path.join(a.sheet, "icon_metrics.json"), "w") as f:
        json.dump(report, f, ensure_ascii=False, indent=1)

    bad = [r for r in report
           if r.get("empty") or r["size"] != [256, 256] or r["mode"] != "RGBA"
           or min(r["margin"]) < 4 or any(c != 0 for c in r["corner_alpha"])]
    print("[check] icons=%d bad=%d" % (len(report), len(bad)))
    for r in bad:
        print("   BAD", r)
    print("[fill] min=%.3f max=%.3f" % (min(r["fill"] for r in report),
                                        max(r["fill"] for r in report)))
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
