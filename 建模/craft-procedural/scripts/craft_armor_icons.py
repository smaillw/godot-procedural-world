"""护甲图标后处理（2026-12-15，跟 icon_finish.py 同一套留白/提亮口径，但不加描边）。

需求明确要求「256×256 透明底、无描边」，所以这里只做：
  1. 按 alpha 裁到内容 → 等比缩放到画布 86%（长边）→ 居中；
  2. 沿用 icon_finish.py 的 LIFT_GAMMA / LIFT_GAIN 提亮（跟既有 53 张图标同一亮度）；
  3. 出每部位 4 档对照图 + 全量 128 px 总览，放到 previews/equipment_20261215/。

运行：
    python craft_armor_icons.py
"""
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
ICONDIR = os.path.normpath(os.path.join(ROOT, "..", "godot", "assets", "icons", "craft"))
PREVDIR = os.path.join(ROOT, "previews", "equipment_20261215")

CANVAS = 256
FILL = 0.86
LIFT_GAMMA = 0.90
LIFT_GAIN = 1.10
UI_BG = (15, 19, 24, 255)

TIERS = ["straw", "hide", "iron", "obsidian"]
SLOTS = ["head", "body", "shoulders", "arms", "belt", "legs", "feet"]


def lift(im):
    lut = [min(255, int(round(((i / 255.0) ** LIFT_GAMMA) * 255.0 * LIFT_GAIN)))
           for i in range(256)]
    r, g, b, a = im.split()
    return Image.merge("RGBA", (r.point(lut), g.point(lut), b.point(lut), a))


def normalize(path):
    im = Image.open(path).convert("RGBA")
    bbox = im.getchannel("A").getbbox()
    if bbox is None:
        return im
    content = im.crop(bbox)
    target = int(CANVAS * FILL)
    w, h = content.size
    k = target / float(max(w, h))
    content = content.resize((max(1, int(w * k)), max(1, int(h * k))), Image.LANCZOS)
    content = lift(content)
    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    canvas.paste(content, ((CANVAS - content.width) // 2,
                           (CANVAS - content.height) // 2), content)
    return canvas


def slot_sheet(slot, name):
    pad, lab = 10, 16
    cell = CANVAS + pad * 2
    W, H = 4 * cell + pad, cell + pad + lab
    img = Image.new("RGBA", (W, H), UI_BG)
    d = ImageDraw.Draw(img)
    d.text((pad, 3), "craft_armor_%s_*  (256 px, no outline)" % slot, fill=(220, 210, 180, 255))
    for i, t in enumerate(TIERS):
        x = pad + i * cell
        y = pad + lab
        d.rectangle([x, y, x + cell - 2, y + cell - 2], fill=(20, 25, 32, 255),
                    outline=(255, 255, 255, 26))
        p = os.path.join(ICONDIR, "craft_armor_%s_%s.png" % (slot, t))
        if os.path.exists(p):
            img.alpha_composite(Image.open(p).convert("RGBA"), (x + pad - 1, y + pad - 1))
        d.text((x + 2, y + cell), t, fill=(150, 158, 170, 255))
    out = os.path.join(PREVDIR, name)
    img.convert("RGB").save(out)
    print("[sheet]", out, img.size)


def overview(px, name):
    pad, lab = 8, 14
    cell = px + pad * 2
    W = 4 * cell + pad
    H = len(SLOTS) * (cell + lab) + pad + lab
    img = Image.new("RGBA", (W, H), UI_BG)
    d = ImageDraw.Draw(img)
    d.text((pad, 2), "28 armor icons @ %d px" % px, fill=(220, 210, 180, 255))
    for r, slot in enumerate(SLOTS):
        for c, t in enumerate(TIERS):
            x = pad + c * cell
            y = pad + lab + r * (cell + lab)
            d.rectangle([x, y, x + cell - 2, y + cell - 2], fill=(20, 25, 32, 255),
                        outline=(255, 255, 255, 26))
            p = os.path.join(ICONDIR, "craft_armor_%s_%s.png" % (slot, t))
            if os.path.exists(p):
                ic = Image.open(p).convert("RGBA").resize((px, px), Image.LANCZOS)
                img.alpha_composite(ic, (x + pad - 1, y + pad - 1))
            if c == 0:
                d.text((x + 2, y + cell), slot, fill=(150, 158, 170, 255))
    out = os.path.join(PREVDIR, name)
    img.convert("RGB").save(out)
    print("[sheet]", out, img.size)


if __name__ == "__main__":
    n = 0
    for slot in SLOTS:
        for t in TIERS:
            p = os.path.join(ICONDIR, "craft_armor_%s_%s.png" % (slot, t))
            if not os.path.exists(p):
                print("[miss]", p)
                continue
            normalize(p).save(p)
            n += 1
    print("[finish] normalized", n, "icons (no outline)")
    for slot in SLOTS:
        slot_sheet(slot, "sheet_%s.png" % slot)
    overview(128, "sheet_all_128.png")
