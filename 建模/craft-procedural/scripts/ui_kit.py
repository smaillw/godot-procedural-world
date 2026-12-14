# -*- coding: utf-8 -*-
"""UI 套件产线（普通 Python / PIL，2026-11-26 spike）。

与图标同族：同一套色板 hex、同一 2px 描边色、同一「左上受光」方向。
产出 nine-slice 源（24px，corner=8）+ 一张 48px 对照表。
新 UI 件 = 调参数（尺寸/圆角/色调），不逐张手绘。

运行：python ui_kit.py
"""
import os

from PIL import Image, ImageDraw

OUT = r"D:\游戏\_shots\icon_line"
BG = (15, 19, 24)
CARD = (20, 25, 32)
OUTLINE = (10, 12, 17)

PAL = {
    "wood":     ("#5A4228", "#805E39", "#33251A"),
    "stone":    ("#7B7D82", "#AAAEB4", "#4B4D52"),
    "iron":     ("#59616D", "#8995A3", "#2B3036"),
    "obsidian": ("#1A1D26", "#7C8AA0", "#0E1016"),
}


def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def bevel(d, box, mid, light, dark, recess=False):
    x0, y0, x1, y1 = box
    d.rectangle(box, fill=mid)
    t, b = (dark, light) if recess else (light, dark)
    d.line([(x0, y0), (x1, y0)], fill=t, width=2)   # top
    d.line([(x0, y0), (x0, y1)], fill=t, width=2)   # left
    d.line([(x0, y1), (x1, y1)], fill=b, width=2)   # bottom
    d.line([(x1, y0), (x1, y1)], fill=b, width=2)   # right


def outline(d, box):
    x0, y0, x1, y1 = box
    d.rectangle([x0 - 2, y0 - 2, x1 + 2, y1 + 2], outline=OUTLINE, width=2)


def slot(tone, s=24):
    mid, light, dark = (rgb(x) for x in PAL[tone])
    im = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    bevel(d, (2, 2, s - 3, s - 3), CARD, light, dark, recess=True)
    outline(d, (2, 2, s - 3, s - 3))
    return im


def button(tone, s=24):
    mid, light, dark = (rgb(x) for x in PAL[tone])
    im = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    bevel(d, (2, 2, s - 3, s - 3), mid, light, dark)
    outline(d, (2, 2, s - 3, s - 3))
    return im


def bar(tone, s=24, frac=0.6):
    mid, light, dark = (rgb(x) for x in PAL[tone])
    im = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    bevel(d, (2, 8, s - 3, s - 9), CARD, light, dark, recess=True)
    fx = int(2 + (s - 5) * frac)
    bevel(d, (3, 9, fx, s - 10), mid, light, dark)
    outline(d, (2, 8, s - 3, s - 9))
    return im


def main():
    os.makedirs(OUT, exist_ok=True)
    kinds = {"slot": slot, "button": button, "bar": bar}
    for tone in PAL:
        for kn, fn in kinds.items():
            fn(tone).save(os.path.join(OUT, "ui_%s_%s.png" % (kn, tone)))
    # 48px 对照表
    px = 48
    pad = 10
    tones = list(PAL)
    cols = len(tones)
    rows = len(kinds)
    img = Image.new("RGB", (cols * (px + pad) + pad, rows * (px + pad + 14) + pad), BG)
    d = ImageDraw.Draw(img)
    for r, (kn, fn) in enumerate(kinds.items()):
        for c, tone in enumerate(tones):
            x = pad + c * (px + pad)
            y = pad + r * (px + pad + 14)
            d.text((x, y), "%s/%s" % (kn, tone), fill=(150, 158, 170))
            ic = fn(tone).resize((px, px), Image.NEAREST)
            img.paste(ic, (x, y + 14), ic)
    img.save(os.path.join(OUT, "ui_kit_sheet.png"))
    print("[ui_kit] sheet", os.path.join(OUT, "ui_kit_sheet.png"))


if __name__ == "__main__":
    main()