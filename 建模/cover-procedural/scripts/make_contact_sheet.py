# -*- coding: utf-8 -*-
"""把 cover_litter / cover_mud 的单件预览拼成带标签的对照表。"""
import os

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOCS = os.path.join(os.path.dirname(ROOT), "godot", "docs")
OUT = os.path.join(DOCS, "COVER_LITTER_MUD_20261202_contact.png")

ITEMS = [
    ("cover_litter_20261202", "qt_cover_litter_mat_a.png", "落叶毯垫 A",
     "qt_cover_litter_mat_a · 296 tri · 3.50×3.06 m"),
    ("cover_litter_20261202", "qt_cover_litter_mat_b.png", "落叶毯垫 B",
     "qt_cover_litter_mat_b · 312 tri · 3.78×3.03 m"),
    ("cover_litter_20261202", "qt_cover_litter_twigs.png", "枯枝束",
     "qt_cover_litter_twigs · 76 tri · 1.00×0.61 m"),
    ("cover_litter_20261202", "qt_cover_litter_rot.png", "腐叶堆",
     "qt_cover_litter_rot · 118 tri · 0.94×0.76 m"),
    ("cover_mud_20261202", "qt_cover_mud_shell_wet.png", "湿泥壳",
     "qt_cover_mud_shell_wet · 294 tri · 3.40×2.42 m"),
    ("cover_mud_20261202", "qt_cover_mud_shell_dry.png", "干泥壳",
     "qt_cover_mud_shell_dry · 192 tri · 3.58×2.56 m"),
    ("cover_mud_20261202", "qt_cover_mud_tread.png", "踩踏痕",
     "qt_cover_mud_tread · 78 tri · 0.95×0.70 m"),
]


def _font(size):
    for p in (r"C:\Windows\Fonts\msyh.ttc", r"C:\Windows\Fonts\simhei.ttf",
              r"C:\Windows\Fonts\simsun.ttc"):
        if os.path.exists(p):
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                pass
    return ImageFont.load_default()


def main():
    cols, cell, pad, label_h, head_h = 4, 340, 18, 54, 86
    rows = (len(ITEMS) + cols - 1) // cols
    W = pad + cols * (cell + pad)
    H = head_h + rows * (cell + label_h + pad) + pad
    img = Image.new("RGB", (W, H), (28, 30, 27))
    d = ImageDraw.Draw(img)
    title = _font(30)
    sub = _font(15)
    lab = _font(18)
    small = _font(13)
    d.text((pad, 18), "地表覆盖：林下落叶层 / 湿泥壳", font=title, fill=(232, 226, 210))
    d.text((pad, 56), "独立资产 · 全四边形 + 顶点色 · 目标覆盖率与密度见设计说明",
           font=sub, fill=(168, 170, 156))

    for i, (subdir, fn, name, meta) in enumerate(ITEMS):
        p = os.path.join(DOCS, subdir, fn)
        if not os.path.exists(p):
            print("missing", p)
            continue
        im = Image.open(p).convert("RGB")
        im = im.resize((cell, cell), Image.LANCZOS)
        cx = pad + (i % cols) * (cell + pad)
        cy = head_h + (i // cols) * (cell + label_h + pad)
        img.paste(im, (cx, cy))
        d.rectangle([cx, cy, cx + cell, cy + cell], outline=(70, 74, 66), width=1)
        d.text((cx, cy + cell + 7), name, font=lab, fill=(236, 230, 212))
        d.text((cx, cy + cell + 31), meta, font=small, fill=(150, 154, 140))

    img.save(OUT, optimize=True)
    print("saved", OUT, img.size)


if __name__ == "__main__":
    main()
